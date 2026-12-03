import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../borrow/borrow_screens.dart';
import '../components/components_screens.dart';
import '../issues/issue_screens.dart';
import '../lecturer/lecturer_screens.dart';
import '../teams/team_screens.dart';

final projectDetailProvider = FutureProvider.autoDispose.family<Project, String>((ref, id) async {
  return Project(await ref.watch(apiProvider).get('/api/projects/$id') as Json);
});

/// Reloads every screen that shows project state after the user changes a project: its detail page,
/// Home and the Project tab (team + class projects), the lecturer queues and borrow lists.
/// Realtime only covers changes made by other people, so own actions refresh here.
void refreshProjectViews(WidgetRef ref, String projectId) {
  ref.invalidate(projectDetailProvider(projectId));
  ref.invalidate(classProjectsProvider);
  ref.invalidate(myTeamProvider);
  ref.invalidate(teamProvider);
  ref.invalidate(pendingProjectsProvider);
  ref.invalidate(finalSubmissionsProvider);
  ref.invalidate(lecturerProjectsProvider);
  ref.invalidate(myBorrowsProvider);
}

/// Rejected or cancelled requests are history: the project shows only its current requests, these open on demand.
const _historyStatuses = {'Rejected', 'Cancelled'};

Future<void> _openHistory(BuildContext context, Project p) async {
  final old = p.borrowRequests.where((b) => _historyStatuses.contains(b.status)).toList();
  final id = await pickOption<String>(
    context,
    title: 'Lịch sử đơn',
    message: 'Các đơn bị từ chối hoặc đã hủy',
    options: [for (final b in old) SheetOption('#${b.requestCode} · ${b.status == 'Rejected' ? 'Bị từ chối' : 'Đã hủy'}', b.id)],
  );
  if (id != null && context.mounted) context.push('/borrow/$id');
}

class ProjectDetailScreen extends ConsumerWidget {
  const ProjectDetailScreen({super.key, required this.id});

  final String id;

  void _refresh(WidgetRef ref) => refreshProjectViews(ref, id);

  /// Runs an action on this project. [leave]: the lecturer's decision ends their work on the page,
  /// so go back to the queue they came from (or Home when opened from a notification / link).
  Future<void> _post(
    BuildContext context,
    WidgetRef ref,
    String path,
    String success, {
    Object? body,
    bool leave = false,
  }) async {
    final ok = await runAction(context, () async => ref.read(apiProvider).post(path, body: body), success: success);
    if (!ok) return;
    _refresh(ref);
    if (leave && context.mounted) closePage(context);
  }

  Future<void> _submit(BuildContext context, WidgetRef ref, Project p) async {
    final sent = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => SubmitProjectScreen(project: p)));
    if (sent == true) _refresh(ref);
  }

  Future<void> _approveProject(BuildContext context, WidgetRef ref, Project p, {required bool extra}) async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => ApproveProjectScreen(project: p, extra: extra)),
    );
    if (done != true || !context.mounted) return;
    _refresh(ref);
    closePage(context);
  }

  Future<void> _rejectProject(BuildContext context, WidgetRef ref, Project p, {required bool extra}) async {
    final reason = await askText(
      context,
      title: extra ? 'Từ chối đơn mượn thêm' : 'Từ chối đề tài',
      label: 'Lý do',
      confirm: 'Từ chối',
    );
    if (reason == null || !context.mounted) return;
    await _post(
      context,
      ref,
      '/api/projects/$id/reject',
      extra ? 'Đã từ chối đơn mượn thêm' : 'Đã từ chối đơn mượn',
      body: {'reason': reason},
      leave: true,
    );
  }

  Future<void> _approveFinal(BuildContext context, WidgetRef ref) async {
    final comment = await askText(
      context,
      title: 'Duyệt bài cuối',
      label: 'Nhận xét (không bắt buộc)',
      required: false,
      confirm: 'Duyệt',
    );
    if (comment == null || !context.mounted) return;
    await _post(
      context,
      ref,
      '/api/projects/$id/final-submission/approve',
      'Đã duyệt bài cuối kỳ',
      body: {'comment': comment.isEmpty ? null : comment},
      leave: true,
    );
  }

  Future<void> _returnFinal(BuildContext context, WidgetRef ref) async {
    final comment = await askText(
      context,
      title: 'Yêu cầu chỉnh sửa',
      label: 'Nhận xét cho nhóm',
      confirm: 'Trả lại',
    );
    if (comment == null || !context.mounted) return;
    await _post(
      context,
      ref,
      '/api/projects/$id/final-submission/reject',
      'Đã trả bài để sửa',
      body: {'comment': comment},
      leave: true,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final value = ref.watch(projectDetailProvider(id));
    final p = value.value;
    final isLecturer = user.area == AppArea.lecturer;

    var iAmLeader = false;
    if (p != null && user.area == AppArea.student && p.teamId != null) {
      final team = ref.watch(teamProvider(p.teamId!)).value;
      final me = team?.memberByCode(user.studentCode);
      iAmLeader = team != null && me != null && me.studentProfileId == team.leaderId;
    }

    // One main action at the bottom; the less frequent ones live in the ⋮ menu.
    final menu = <MenuAction>[];
    final bottom = <Widget>[];
    if (p != null) {
      final approvedOpen = p.status == 'Approved' && !p.finalLocked;
      // A pending borrow request on an approved project is the supplementary one (only one at a time).
      final extraPending = p.borrowRequests.any((b) => b.status == 'Pending');
      if (iAmLeader && p.isEditable) {
        menu.add(
          MenuAction('Sửa đề tài', CupertinoIcons.pencil, () async {
            await context.push('/projects/${p.id}/edit');
            _refresh(ref);
          }),
        );
        bottom.add(FilledButton(onPressed: () => _submit(context, ref, p), child: const Text('Gửi duyệt')));
      }
      if (iAmLeader && p.status == 'Submitted') {
        menu.add(
          MenuAction(
            'Rút đơn gửi duyệt',
            CupertinoIcons.arrow_uturn_left,
            () => _post(context, ref, '/api/projects/$id/withdraw', 'Đã rút project về nháp'),
          ),
        );
      }
      if (iAmLeader && approvedOpen) {
        if (extraPending) {
          menu.add(
            MenuAction('Rút đơn mượn thêm', CupertinoIcons.arrow_uturn_left, () async {
              final ok = await confirmAction(context, 'Rút lại đơn mượn thêm đang chờ giảng viên duyệt?');
              if (!ok || !context.mounted) return;
              await _post(context, ref, '/api/projects/$id/supplementary-borrow/withdraw', 'Đã rút lại đơn mượn thêm');
            }),
          );
        } else {
          final deadline = ref.watch(borrowDeadlineProvider(p.id)).value;
          var label = 'Mượn thêm linh kiện';
          if (deadline != null && deadline['supplementaryRemainingCount'] != null) {
            label = 'Mượn thêm linh kiện (còn ${deadline['supplementaryRemainingCount']} lượt)';
          }
          menu.add(
            MenuAction(label, CupertinoIcons.cart_badge_plus, () async {
              await context.push('/projects/$id/borrow-more');
              _refresh(ref);
            }),
          );
        }
        bottom.add(
          FilledButton(
            onPressed: () async {
              if (p.reportUrl == null || p.reportUrl!.trim().isEmpty) {
                showMessage(context, 'Cần tải tệp báo cáo PDF trước khi nộp bài cuối.', error: true);
                return;
              }
              final ok = await confirmAction(
                context,
                'Gửi bài cuối cho giảng viên? Bạn không sửa được sản phẩm trong lúc chờ chấm.',
                confirm: 'Nộp',
              );
              if (ok && context.mounted) {
                await _post(context, ref, '/api/projects/$id/final-submission', 'Đã nộp bài cuối kỳ');
              }
            },
            child: const Text('Nộp bài cuối'),
          ),
        );
      }
      if (isLecturer && (p.status == 'Submitted' || extraPending)) {
        bottom.addAll([
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.danger,
              backgroundColor: AppColors.danger.withValues(alpha: 0.1),
            ),
            onPressed: () => _rejectProject(context, ref, p, extra: p.status == 'Approved'),
            child: const Text('Từ chối'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.success),
            onPressed: () => _approveProject(context, ref, p, extra: p.status == 'Approved'),
            child: const Text('Duyệt'),
          ),
        ]);
      } else if (isLecturer && p.finalStatus == 'Pending') {
        bottom.addAll([
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.danger,
              backgroundColor: AppColors.danger.withValues(alpha: 0.1),
            ),
            onPressed: () => _returnFinal(context, ref),
            child: const Text('Trả lại'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.success),
            onPressed: () => _approveFinal(context, ref),
            child: const Text('Duyệt bài cuối'),
          ),
        ]);
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Đề tài'), actions: [MoreMenu(menu), const SizedBox(width: 4)]),
      bottomNavigationBar: bottom.isEmpty ? null : BottomActions(bottom),
      body: AsyncBody<Project>(
        value: value,
        onRefresh: () async => _refresh(ref),
        builder: (p) {
          final description = (p.description ?? '').trim();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Text(p.title, style: AppText.title().copyWith(fontSize: 24)),
              const SizedBox(height: 2),
              Text([p.teamName, p.classCode].whereType<String>().join(' · '), style: AppText.subhead()),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [StatusBadge(p.status), if (p.finalStatus != null) StatusBadge('Final ${p.finalStatus}')],
              ),
              const SizedBox(height: 18),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
                child: ProjectStepTrack.of(p),
              ),
              if (p.reviewComment != null) ...[
                const SizedBox(height: 12),
                _Note(
                  title: isLecturer
                      ? 'Nhận xét của bạn'
                      : (p.status == 'Rejected' ? 'Giảng viên trả lại' : 'Nhận xét của giảng viên'),
                  text: p.reviewComment!,
                  color: p.status == 'Rejected' ? AppColors.danger : AppColors.primary,
                ),
              ],
              if (p.finalComment != null) ...[
                const SizedBox(height: 12),
                _Note(
                  title: 'Nhận xét bài cuối',
                  text: p.finalComment!,
                  color: p.finalStatus == 'Returned' ? AppColors.danger : AppColors.success,
                ),
              ],
              if (isLecturer) _LecturerPanel(project: p),
              const SectionCaption('Giới thiệu'),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
                child: description.isEmpty
                    ? Text('Chưa có mô tả.', style: AppText.body(color: AppColors.textMuted))
                    : _ExpandableText(description),
              ),
              SectionCaption(
                'Mượn từ lab',
                trailing: p.components.isEmpty ? null : Text('${p.components.length}', style: AppText.footnote()),
              ),
              _ItemList(
                empty: 'Không mượn gì từ lab.',
                items: [for (final c in p.components) (c.componentName, c.componentCode, c.quantity)],
              ),
              if (p.selfSuppliedItems.isNotEmpty) ...[
                SectionCaption(
                  'Tự chuẩn bị',
                  trailing: Text('${p.selfSuppliedItems.length}', style: AppText.footnote()),
                ),
                _ItemList(empty: '', items: [for (final s in p.selfSuppliedItems) (s.itemName, null, s.quantity)]),
              ],
              if (p.borrowRequests.isNotEmpty ||
                  (iAmLeader && p.status == 'Approved' && !p.finalLocked)) ...[
                const SectionCaption('Đơn mượn'),
                GroupedSection(
                  children: [
                    // The leader asks for more components right here (also in the ⋮ menu); one request waits at a time.
                    if (iAmLeader && p.status == 'Approved' && !p.finalLocked)
                      p.borrowRequests.any((b) => b.status == 'Pending')
                          ? GroupedRow(
                              leading: const SettingsIcon(CupertinoIcons.cart_badge_plus, AppColors.textMuted),
                              title: 'Mượn thêm linh kiện',
                              subtitle: 'Đang có đơn mượn thêm chờ giảng viên duyệt',
                              chevron: false,
                            )
                          : GroupedRow(
                              leading: const SettingsIcon(CupertinoIcons.cart_badge_plus, AppColors.primary),
                              title: 'Mượn thêm linh kiện',
                              titleColor: AppColors.primary,
                              onTap: () async {
                                await context.push('/projects/${p.id}/borrow-more');
                                _refresh(ref);
                              },
                            ),
                    for (final b in p.borrowRequests.where((b) => !_historyStatuses.contains(b.status)))
                      GroupedRow(
                        title: '#${b.requestCode}',
                        subtitle: b.isSupplementary ? 'Mượn thêm · Hạn ${formatDate(b.dueDate)}' : 'Hạn ${formatDate(b.dueDate)}',
                        trailing: StatusBadge(b.displayStatus),
                        onTap: () => context.push('/borrow/${b.id}'),
                      ),
                    if (p.borrowRequests.any((b) => _historyStatuses.contains(b.status)))
                      GroupedRow(
                        title: 'Lịch sử đơn',
                        subtitle:
                            '${p.borrowRequests.where((b) => _historyStatuses.contains(b.status)).length} đơn bị từ chối hoặc đã hủy',
                        onTap: () => _openHistory(context, p),
                      ),
                  ],
                ),
              ],
              if (isLecturer && p.borrowRequests.isNotEmpty) ProjectIssuesSection(projectId: p.id),
              if (p.status == 'Approved') ...[
                SectionCaption(
                  'Sản phẩm cuối',
                  trailing: Text('${p.deliverablesDone}/5', style: AppText.footnote()),
                ),
                _Deliverables(project: p, editable: iAmLeader && !p.finalLocked, onChanged: () => _refresh(ref)),
                SectionFooter(
                  iAmLeader && !p.finalLocked
                      ? 'Bấm vào từng dòng để thêm hoặc đổi, sau đó nộp bài cuối.'
                      : 'Trưởng nhóm chia sẻ để chấm bài cuối.',
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Text cut to 4 lines with an App Store style "more" to show the rest.
class _ExpandableText extends StatefulWidget {
  const _ExpandableText(this.text);

  final String text;

  @override
  State<_ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<_ExpandableText> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final style = AppText.body();
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: style),
          maxLines: 4,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: box.maxWidth);
        final long = painter.didExceedMaxLines;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              alignment: Alignment.topCenter,
              child: Text(
                widget.text,
                style: style,
                maxLines: _open ? null : 4,
                overflow: _open ? TextOverflow.visible : TextOverflow.ellipsis,
              ),
            ),
            if (long)
              Align(
                alignment: Alignment.centerRight,
                child: CupertinoButton(
                  padding: const EdgeInsets.only(top: 4),
                  minimumSize: const Size(0, 0),
                  onPressed: () => setState(() => _open = !_open),
                  child: Text(_open ? 'less' : 'more', style: AppText.body(color: AppColors.primary)),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Grouped list of (name, code, quantity) showing the first 3 rows and a "Show All" row for the rest.
class _ItemList extends StatefulWidget {
  const _ItemList({required this.items, required this.empty});

  final List<(String, String?, int)> items;
  final String empty;

  @override
  State<_ItemList> createState() => _ItemListState();
}

class _ItemListState extends State<_ItemList> {
  static const _preview = 3;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) {
      return GroupedSection(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(widget.empty, style: AppText.body(color: AppColors.textMuted)),
          ),
        ],
      );
    }
    final shown = _all ? items : items.take(_preview).toList();
    return GroupedSection(
      children: [
        for (final (name, code, qty) in shown)
          GroupedRow(
            title: name,
            subtitle: code,
            trailing: Text('×$qty', style: AppText.body(color: AppColors.textMuted)),
          ),
        if (items.length > _preview)
          InkWell(
            onTap: () => setState(() => _all = !_all),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _all ? 'Thu gọn' : 'Xem tất cả (${items.length})',
                      style: AppText.body(color: AppColors.primary),
                    ),
                  ),
                  Icon(
                    _all ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
                    size: 15,
                    color: AppColors.primary,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.title, required this.text, required this.color});

  final String title;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(fontWeight: FontWeight.w700, color: color),
          ),
          const SizedBox(height: 4),
          Text(text),
        ],
      ),
    );
  }
}

/// Report PDF, source ZIP and GitHub / slide / demo links required for the final submission,
/// as a checklist: tap a row to add it, or to open / replace / remove what is there.
class _Deliverables extends ConsumerWidget {
  const _Deliverables({required this.project, required this.editable, required this.onChanged});

  final Project project;
  final bool editable;
  final VoidCallback onChanged;

  Future<void> _upload(BuildContext context, WidgetRef ref, String kind) async {
    final ext = kind == 'report' ? 'pdf' : 'zip';
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: [ext]);
    final file = files.isEmpty ? null : files.first;
    if (file == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      // Bytes work everywhere; a file path does not exist in the web build.
      final part = MultipartFile.fromBytes(await file.readAsBytes(), filename: file.name);
      await ref.read(apiProvider).put('/api/projects/${project.id}/$kind', body: FormData.fromMap({'file': part}));
    }, success: 'Đã tải lên');
    if (ok) onChanged();
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, String kind) async {
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).delete('/api/projects/${project.id}/$kind');
    }, success: 'Đã xoá file');
    if (ok) onChanged();
  }

  /// Edits one link in an iOS alert; the API saves all three links together.
  Future<void> _editLink(BuildContext context, WidgetRef ref, String label, String field, String? current) async {
    final controller = TextEditingController(text: current);
    final value = await showCupertinoDialog<String>(
      context: context,
      builder: (dialog) => CupertinoAlertDialog(
        title: Text(label),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
            controller: controller,
            autofocus: true,
            placeholder: 'https://',
            keyboardType: TextInputType.url,
            autocorrect: false,
          ),
        ),
        actions: [
          CupertinoDialogAction(onPressed: () => Navigator.pop(dialog), child: const Text('Hủy')),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(dialog, controller.text.trim()),
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
    if (value == null || !context.mounted) return;
    final links = {'githubUrl': project.githubUrl, 'slideUrl': project.slideUrl, 'demoVideoUrl': project.demoVideoUrl}
      ..[field] = value.isEmpty ? null : value;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).put('/api/projects/${project.id}/links', body: links);
    }, success: 'Đã lưu liên kết');
    if (ok) onChanged();
  }

  /// Open / Replace / Remove for something already added.
  void _actions(
    BuildContext context, {
    required String title,
    required VoidCallback open,
    VoidCallback? replace,
    VoidCallback? remove,
  }) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheet) => CupertinoActionSheet(
        title: Text(title),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(sheet);
              open();
            },
            child: const Text('Mở'),
          ),
          if (replace != null)
            CupertinoActionSheetAction(
              onPressed: () {
                Navigator.pop(sheet);
                replace();
              },
              child: const Text('Thay'),
            ),
          if (remove != null)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.pop(sheet);
                remove();
              },
              child: const Text('Xóa'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(onPressed: () => Navigator.pop(sheet), child: const Text('Huỷ')),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget status(bool done) => Icon(
      done ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
      color: done ? AppColors.success : const Color(0xFFC7C7CC),
      size: 24,
    );
    Widget? addLabel(bool done) =>
        !done && editable ? Text('Thêm', style: AppText.body(color: AppColors.primary)) : null;

    GroupedRow fileRow(String label, String kind, String? url) {
      final done = url != null;
      return GroupedRow(
        leading: status(done),
        title: label,
        subtitle: done ? 'Đã tải lên' : null,
        trailing: addLabel(done),
        onTap: done
            ? () => editable
                  ? _actions(
                      context,
                      title: label,
                      open: () => openUrl(context, url),
                      replace: () => _upload(context, ref, kind),
                      remove: () => _remove(context, ref, kind),
                    )
                  : openUrl(context, url)
            : editable
            ? () => _upload(context, ref, kind)
            : null,
      );
    }

    GroupedRow linkRow(String label, String field, String? url) {
      final done = url != null;
      return GroupedRow(
        leading: status(done),
        title: label,
        subtitle: url,
        trailing: addLabel(done),
        onTap: done
            ? () => editable
                  ? _actions(
                      context,
                      title: label,
                      open: () => openUrl(context, url),
                      replace: () => _editLink(context, ref, label, field, url),
                      remove: null,
                    )
                  : openUrl(context, url)
            : editable
            ? () => _editLink(context, ref, label, field, null)
            : null,
      );
    }

    return GroupedSection(
      dividerIndent: 52,
      children: [
        fileRow('Báo cáo (PDF, bắt buộc)', 'report', project.reportUrl),
        fileRow('Mã nguồn (ZIP)', 'source-code', project.sourceCodeUrl),
        linkRow('Kho GitHub', 'githubUrl', project.githubUrl),
        linkRow('Đường dẫn slide', 'slideUrl', project.slideUrl),
        linkRow('Đường dẫn video giới thiệu', 'demoVideoUrl', project.demoVideoUrl),
      ],
    );
  }
}

class _ComponentLine {
  _ComponentLine({required this.componentId, required this.code, required this.name, required this.quantity});

  final String componentId;
  final String code;
  final String name;
  int quantity;
}

class _SelfLine {
  _SelfLine(this.name, this.quantity);

  final String name;
  int quantity;
}

/// Create a project for a team ([teamId]) or edit an existing one ([projectId]).
class ProjectFormScreen extends ConsumerStatefulWidget {
  const ProjectFormScreen({super.key, this.teamId, this.projectId});

  final String? teamId;
  final String? projectId;

  @override
  ConsumerState<ProjectFormScreen> createState() => _ProjectFormScreenState();
}

class _ProjectFormScreenState extends ConsumerState<ProjectFormScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _components = <_ComponentLine>[];
  final _selfItems = <_SelfLine>[];
  bool _loading = false;
  bool _saving = false;
  bool _suggesting = false;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    if (widget.projectId != null) _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final p = await ref.read(projectDetailProvider(widget.projectId!).future);
      _title.text = p.title;
      _description.text = p.description ?? '';
      _components.addAll(
        p.components.map(
          (c) => _ComponentLine(
            componentId: c.componentId,
            code: c.componentCode,
            name: c.componentName,
            quantity: c.quantity,
          ),
        ),
      );
      _selfItems.addAll(p.selfSuppliedItems.map((s) => _SelfLine(s.itemName, s.quantity)));
    } on ApiException catch (e) {
      _error = e;
    }
    if (mounted) setState(() => _loading = false);
  }

  void _addComponent(String id, String code, String name, int quantity) {
    final existing = _components.where((c) => c.componentId == id).firstOrNull;
    setState(() {
      if (existing != null) {
        existing.quantity += quantity;
      } else {
        _components.add(_ComponentLine(componentId: id, code: code, name: name, quantity: quantity));
      }
    });
  }

  /// Class of the project, so the picker shows only the list of the course's lab.
  Future<String?> _classId() async {
    try {
      if (widget.projectId != null) {
        return (await ref.read(projectDetailProvider(widget.projectId!).future)).json['classId'] as String?;
      }
      if (widget.teamId != null) return (await ref.read(teamProvider(widget.teamId!).future)).classId;
    } on ApiException {
      return null;
    }
    return null;
  }

  Future<void> _pickComponent() async {
    final classId = await _classId();
    if (!mounted) return;
    final picked = await Navigator.of(context).push<ComponentSummary>(
        MaterialPageRoute(builder: (_) => ComponentCatalogScreen(pickMode: true, keptByLab: true, classId: classId)));
    if (picked != null) _addComponent(picked.id, picked.code, picked.name, 1);
  }

  Future<void> _addSelfItem() async {
    final name = await askText(context, title: 'Món tự chuẩn bị', label: 'Ví dụ: pin 9V', confirm: 'Thêm');
    if (name != null && name.isNotEmpty) setState(() => _selfItems.add(_SelfLine(name, 1)));
  }

  Future<void> _suggest() async {
    if (_description.text.trim().length < 10) {
      showMessage(context, 'Viết mô tả project trước để AI gợi ý linh kiện', error: true);
      return;
    }
    setState(() => _suggesting = true);
    try {
      final data =
          await ref
                  .read(apiProvider)
                  .post('/api/projects/suggest-components', body: {'description': _description.text.trim()})
              as Json;
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _SuggestionSheet(
          data: data,
          onAdd: _addComponent,
          onAddSelf: (name, qty) {
            setState(() => _selfItems.add(_SelfLine(name, qty)));
          },
        ),
      );
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = ApiException('Nhập tên project'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = {
      'title': _title.text.trim(),
      'description': _description.text.trim().isEmpty ? null : _description.text.trim(),
      'components': _components.map((c) => {'componentId': c.componentId, 'quantity': c.quantity}).toList(),
      'selfSuppliedItems': _selfItems.map((s) => {'itemName': s.name, 'quantity': s.quantity}).toList(),
    };
    try {
      final api = ref.read(apiProvider);
      if (widget.projectId == null) {
        final data = await api.post('/api/teams/${widget.teamId}/project', body: body) as Json;
        if (!mounted) return;
        showMessage(context, 'Đã tạo project (bản nháp)');
        context.pushReplacement('/projects/${data['projectId']}');
      } else {
        await api.put('/api/projects/${widget.projectId}', body: body);
        refreshProjectViews(ref, widget.projectId!);
        if (!mounted) return;
        showMessage(context, 'Đã lưu project');
        closePage(context);
      }
    } on ApiException catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool get _canSave => _title.text.trim().isNotEmpty && !_saving && !_loading;

  @override
  Widget build(BuildContext context) {
    final editing = widget.projectId != null;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 84,
        leading: CupertinoButton(
          padding: const EdgeInsets.only(left: 16),
          onPressed: () => closePage(context),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Hủy', style: AppText.body(color: AppColors.primary)),
          ),
        ),
        title: Text(editing ? 'Sửa đề tài' : 'Đề tài mới'),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.only(left: 8, right: 16),
            onPressed: _canSave ? _save : null,
            child: _saving
                ? const CupertinoActivityIndicator()
                : Text('Lưu', style: AppText.headline(color: _canSave ? AppColors.primary : const Color(0xFFC4C4C7))),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CupertinoActivityIndicator(radius: 13))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.danger.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(CupertinoIcons.exclamationmark_circle_fill, color: AppColors.danger, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!.errors.isEmpty
                                ? _error!.message
                                : _error!.errors.values.expand((e) => e).join('\n'),
                            style: AppText.subhead(color: AppColors.danger),
                          ),
                        ),
                      ],
                    ),
                  ),
                // Title + description in one white block, like New Reminder.
                GroupedSection(
                  children: [
                    _PlainField(
                      controller: _title,
                      hint: 'Tiêu đề',
                      style: AppText.headline().copyWith(fontSize: 17),
                      autofocus: !editing,
                      onChanged: (_) => setState(() {}),
                    ),
                    _PlainField(
                      controller: _description,
                      hint: 'Nhóm sẽ làm gì?',
                      minLines: 4,
                      maxLines: 10,
                    ),
                  ],
                ),
                const SectionFooter('Cần có mô tả trước khi gửi duyệt.'),
                const SizedBox(height: 20),
                GroupedSection(
                  children: [
                    GroupedRow(
                      leading: const _GradientIcon(CupertinoIcons.sparkles),
                      title: 'Gợi ý linh kiện',
                      subtitle: 'Dựa trên mô tả của bạn',
                      trailing: _suggesting ? const CupertinoActivityIndicator() : null,
                      onTap: _suggesting ? null : _suggest,
                    ),
                  ],
                ),
                SectionCaption(
                  'Mượn từ lab',
                  trailing: _components.isEmpty ? null : Text('${_components.length}', style: AppText.footnote()),
                ),
                GroupedSection(
                  children: [
                    for (final c in _components)
                      _LineRow(
                        key: ObjectKey(c),
                        title: c.name,
                        subtitle: c.code,
                        quantity: c.quantity,
                        onQuantity: (v) => setState(() => c.quantity = v),
                        onDelete: () => setState(() => _components.remove(c)),
                      ),
                    _AddRow('Thêm từ danh mục lab', onTap: _pickComponent),
                  ],
                ),
                const SectionFooter('Nhóm mượn các món này và trả trước hạn. Vuốt trái để xóa.'),
                const SectionCaption('Tự chuẩn bị'),
                GroupedSection(
                  children: [
                    for (final s in _selfItems)
                      _LineRow(
                        key: ObjectKey(s),
                        title: s.name,
                        quantity: s.quantity,
                        onQuantity: (v) => setState(() => s.quantity = v),
                        onDelete: () => setState(() => _selfItems.remove(s)),
                      ),
                    _AddRow('Thêm món tự chuẩn bị', onTap: _addSelfItem),
                  ],
                ),
                const SectionFooter('Những món lab không cho mượn như pin, vỏ hộp. Nhóm tự chuẩn bị.'),
                const SizedBox(height: 28),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(CupertinoIcons.doc_text, size: 14, color: AppColors.textMuted),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        editing
                            ? 'Thay đổi ở trạng thái Nháp cho đến khi gửi.'
                            : 'Bấm Lưu để giữ bản nháp. Trưởng nhóm gửi duyệt sau.',
                        style: AppText.footnote(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

/// Borderless text field that sits inside a [GroupedSection] row.
class _PlainField extends StatelessWidget {
  const _PlainField({
    required this.controller,
    required this.hint,
    this.style,
    this.minLines = 1,
    this.maxLines = 1,
    this.autofocus = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final TextStyle? style;
  final int minLines;
  final int maxLines;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: autofocus,
      minLines: minLines,
      maxLines: maxLines,
      onChanged: onChanged,
      textCapitalization: TextCapitalization.sentences,
      style: style ?? AppText.body(),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: (style ?? AppText.body()).copyWith(color: const Color(0xFFC4C4C6), fontWeight: FontWeight.w400),
        filled: false,
        isDense: true,
        contentPadding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
      ),
    );
  }
}

/// Rounded-square icon with the purple-blue gradient Apple uses for intelligence features.
class _GradientIcon extends StatelessWidget {
  const _GradientIcon(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF5E5CE6), Color(0xFFBF5AF2), Color(0xFFFF6482)],
        ),
      ),
      child: Icon(icon, color: Colors.white, size: 18),
    );
  }
}

/// Item row with an iOS stepper; swipe left to delete.
class _LineRow extends StatelessWidget {
  const _LineRow({
    super.key,
    required this.title,
    required this.quantity,
    required this.onQuantity,
    required this.onDelete,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final int quantity;
  final ValueChanged<int> onQuantity;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Dismissible(
      key: key!,
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDelete(),
      background: Container(
        color: AppColors.danger,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        child: Text('Xóa', style: AppText.headline(color: Colors.white)),
      ),
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(16, 9, 12, 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.body()),
                  if (subtitle != null) Text(subtitle!, style: AppText.footnote()),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 28,
              child: Text(
                '×$quantity',
                textAlign: TextAlign.right,
                style: AppText.body(color: AppColors.textMuted),
              ),
            ),
            const SizedBox(width: 10),
            _Stepper(value: quantity, onChanged: onQuantity),
          ],
        ),
      ),
    );
  }
}

/// UIStepper look-alike: grey capsule split into − and +.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget half(IconData icon, VoidCallback? onTap) => CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(44, 30),
      onPressed: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap();
            },
      child: Icon(icon, size: 16, color: onTap == null ? const Color(0xFFC4C4C7) : AppColors.label),
    );

    return Container(
      height: 30,
      decoration: BoxDecoration(color: AppColors.fill, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          half(CupertinoIcons.minus, value > 1 ? () => onChanged(value - 1) : null),
          Container(width: 0.5, height: 18, color: const Color(0xFFC4C4C7)),
          half(CupertinoIcons.plus, () => onChanged(value + 1)),
        ],
      ),
    );
  }
}

/// Last row of a list section: green ⊕ and a blue label, like "add phone" in Contacts.
class _AddRow extends StatelessWidget {
  const _AddRow(this.label, {required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            const Icon(CupertinoIcons.plus_circle_fill, color: AppColors.success, size: 22),
            const SizedBox(width: 12),
            Text(label, style: AppText.body(color: AppColors.primary)),
          ],
        ),
      ),
    );
  }
}

/// Leader of an approved project asks for components on top of the approved list.
/// Creates a Pending borrow request the class lecturer approves like a project submission.
class SupplementaryBorrowScreen extends ConsumerStatefulWidget {
  const SupplementaryBorrowScreen({super.key, required this.projectId});

  final String projectId;

  @override
  ConsumerState<SupplementaryBorrowScreen> createState() => _SupplementaryBorrowScreenState();
}

class _SupplementaryBorrowScreenState extends ConsumerState<SupplementaryBorrowScreen> {
  static const _reasonMax = 250;

  final _reason = TextEditingController();
  final _components = <_ComponentLine>[];
  bool _saving = false;
  ApiException? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _pickComponent() async {
    String? classId;
    try {
      classId = (await ref.read(projectDetailProvider(widget.projectId).future)).json['classId'] as String?;
    } on ApiException {
      classId = null;
    }
    if (!mounted) return;
    final picked = await Navigator.of(context).push<ComponentSummary>(
        MaterialPageRoute(builder: (_) => ComponentCatalogScreen(pickMode: true, keptByLab: true, classId: classId)));
    if (picked == null) return;
    final existing = _components.where((c) => c.componentId == picked.id).firstOrNull;
    setState(() {
      if (existing != null) {
        existing.quantity++;
      } else {
        _components.add(_ComponentLine(componentId: picked.id, code: picked.code, name: picked.name, quantity: 1));
      }
    });
  }

  String? _validate() {
    if (_reason.text.trim().isEmpty) return 'Vui lòng nhập lý do mượn thêm';
    if (_components.isEmpty) return 'Cần chọn ít nhất 1 linh kiện';
    return null;
  }

  Future<void> _submit() async {
    final problem = _validate();
    if (problem != null) {
      setState(() => _error = ApiException(problem));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(apiProvider)
          .post(
            '/api/projects/${widget.projectId}/supplementary-borrow',
            body: {
              'reason': _reason.text.trim(),
              'components': _components.map((c) => {'componentId': c.componentId, 'quantity': c.quantity}).toList(),
            },
          );
      ref.invalidate(projectDetailProvider(widget.projectId));
      ref.invalidate(borrowDeadlineProvider(widget.projectId));
      if (!mounted) return;
      showMessage(context, 'Đã gửi đơn mượn thêm, chờ giảng viên duyệt');
      context.pop();
    } on ApiException catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget stepper(IconData icon, VoidCallback? onPressed, {Color? color}) => CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(34, 34),
          onPressed: onPressed,
          child: Icon(icon, size: 24, color: onPressed == null ? null : color),
        );

    final deadline = ref.watch(borrowDeadlineProvider(widget.projectId)).value;
    final closed = deadline?['canSupplementaryBorrow'] == false;

    return Scaffold(
      appBar: AppBar(title: const Text('Mượn thêm')),
      bottomNavigationBar: BottomActions([
        FilledButton(
          onPressed: _saving || closed ? null : _submit,
          child: _saving ? const CupertinoActivityIndicator(color: Colors.white) : const Text('Gửi giảng viên'),
        ),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!.errors.isEmpty ? _error!.message : _error!.errors.values.expand((e) => e).join('\n'),
                style: AppText.subhead(color: AppColors.danger),
              ),
            ),
          const SectionCaption('Lý do'),
          TextField(
            controller: _reason,
            maxLines: 3,
            maxLength: _reasonMax,
            decoration: const InputDecoration(hintText: 'Vì sao cần mượn thêm?'),
          ),
          _BorrowDeadline(projectId: widget.projectId, supplementary: true),
          SectionCaption(
            'Linh kiện (${_components.length})',
            trailing: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              onPressed: _pickComponent,
              child: Text('Thêm', style: AppText.footnote(color: AppColors.primary).copyWith(fontWeight: FontWeight.w600)),
            ),
          ),
          GroupedSection(
            children: _components.isEmpty
                ? [
                    GroupedRow(
                      leading: const SettingsIcon(CupertinoIcons.plus, AppColors.primary),
                      title: 'Thêm linh kiện',
                      titleColor: AppColors.primary,
                      onTap: _pickComponent,
                    ),
                  ]
                : [
                    for (final c in _components)
                      GroupedRow(
                        title: c.name,
                        subtitle: c.code,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            stepper(CupertinoIcons.minus_circle,
                                c.quantity > 1 ? () => setState(() => c.quantity--) : null),
                            SizedBox(
                              width: 26,
                              child: Text('${c.quantity}', textAlign: TextAlign.center, style: AppText.headline()),
                            ),
                            stepper(CupertinoIcons.plus_circle, () => setState(() => c.quantity++)),
                            stepper(CupertinoIcons.trash, () => setState(() => _components.remove(c)),
                                color: AppColors.danger),
                          ],
                        ),
                      ),
                  ],
          ),
          if (_components.isNotEmpty)
            _BorrowPreview(
              key: ValueKey(_components.map((c) => '${c.componentId}:${c.quantity}').join('|')),
              projectId: widget.projectId,
              lines: [for (final c in _components) {'componentId': c.componentId, 'quantity': c.quantity}],
            ),
          const SectionFooter('Giảng viên của lớp duyệt một lần cho cả đơn. Danh sách đã duyệt giữ nguyên.'),
        ],
      ),
    );
  }
}

/// What sending would create: one borrow request per lab, each approved and handed over on its own.
/// [lines] = the supplementary lines being written; null = the saved project components.
class _BorrowPreview extends ConsumerStatefulWidget {
  const _BorrowPreview({super.key, required this.projectId, this.lines});

  final String projectId;
  final List<Json>? lines;

  @override
  ConsumerState<_BorrowPreview> createState() => _BorrowPreviewState();
}

class _BorrowPreviewState extends ConsumerState<_BorrowPreview> {
  Timer? _debounce;
  Json? _preview;
  String? _error;

  @override
  void initState() {
    super.initState();
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await ref
          .read(apiProvider)
          .post('/api/projects/${widget.projectId}/borrow-preview', body: {'components': widget.lines ?? const []}) as Json;
      if (mounted) setState(() => _preview = data);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final problem = (_preview?['problem'] as String?) ?? _error;
    if (problem != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SectionCaption('Đơn mượn sẽ tạo'),
          GroupedSection(children: [
            GroupedRow(
              leading: const SettingsIcon(CupertinoIcons.exclamationmark_triangle_fill, AppColors.danger),
              title: problem,
              titleColor: AppColors.danger,
            ),
          ]),
        ],
      );
    }
    if (_preview == null) {
      return const Padding(padding: EdgeInsets.all(16), child: Center(child: CupertinoActivityIndicator()));
    }
    final labs = [for (final l in _preview!['labs'] as List? ?? const []) l as Json];
    if (labs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCaption(labs.length == 1 ? 'Sẽ tạo 1 đơn mượn' : 'Sẽ tạo ${labs.length} đơn mượn, mỗi lab giao phần của mình'),
        GroupedSection(
          dividerIndent: 58,
          children: [
            for (final lab in labs)
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.building_2_fill, AppColors.primary),
                title: '${lab['roomCode']} · ${lab['roomName']}',
                subtitle: [
                  for (final line in lab['lines'] as List? ?? const [])
                    '${(line as Json)['componentName']} ×${line['quantity']}',
                ].join(', '),
              ),
          ],
        ),
      ],
    );
  }
}

class _SuggestionSheet extends StatefulWidget {
  const _SuggestionSheet({required this.data, required this.onAdd, required this.onAddSelf});

  final Json data;
  final void Function(String id, String code, String name, int quantity) onAdd;
  final void Function(String name, int quantity) onAddSelf;

  @override
  State<_SuggestionSheet> createState() => _SuggestionSheetState();
}

class _SuggestionSheetState extends State<_SuggestionSheet> {
  final _added = <String>{};

  void _addComponent(Json c) {
    final id = c['componentId'] as String;
    if (_added.contains(id)) return;
    HapticFeedback.selectionClick();
    widget.onAdd(id, c['componentCode'] as String, c['componentName'] as String, c['quantity'] as int);
    setState(() => _added.add(id));
  }

  void _addSelf(Json s) {
    final key = 'self:${s['itemName']}';
    if (_added.contains(key)) return;
    HapticFeedback.selectionClick();
    widget.onAddSelf(s['itemName'] as String, s['quantity'] as int);
    setState(() => _added.add(key));
  }

  Widget _toggle(bool done, VoidCallback onTap) => CupertinoButton(
    padding: EdgeInsets.zero,
    minimumSize: const Size(36, 36),
    onPressed: done ? null : onTap,
    child: Icon(
      done ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.plus_circle,
      color: done ? AppColors.success : AppColors.primary,
      size: 26,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final borrowable = parseList(widget.data['borrowable'], (j) => j);
    final selfSupplied = parseList(widget.data['selfSupplied'], (j) => j);
    final hint = widget.data['hint'] as String?;
    final allAdded =
        borrowable.every((c) => _added.contains(c['componentId'])) &&
        selfSupplied.every((s) => _added.contains('self:${s['itemName']}'));

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      maxChildSize: 0.95,
      builder: (context, controller) => Container(
        decoration: const BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 6),
            Container(
              width: 36,
              height: 5,
              decoration: BoxDecoration(color: const Color(0xFFC7C7CC), borderRadius: BorderRadius.circular(3)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
              child: Row(
                children: [
                  const _GradientIcon(CupertinoIcons.sparkles),
                  const SizedBox(width: 10),
                  Expanded(child: Text('Gợi ý', style: AppText.title())),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    onPressed: () => Navigator.pop(context),
                    child: Text('Xong', style: AppText.headline(color: AppColors.primary)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                children: [
                  if (hint != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                      child: Text(hint, style: AppText.subhead()),
                    ),
                  if (borrowable.isNotEmpty) ...[
                    SectionCaption(
                      'Mượn từ lab',
                      trailing: allAdded
                          ? null
                          : CupertinoButton(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 0),
                              onPressed: () {
                                borrowable.forEach(_addComponent);
                                selfSupplied.forEach(_addSelf);
                              },
                              child: Text(
                                'Thêm tất cả',
                                style: AppText.footnote(color: AppColors.primary, weight: FontWeight.w600),
                              ),
                            ),
                    ),
                    GroupedSection(
                      children: [
                        for (final c in borrowable)
                          GroupedRow(
                            title: '${c['componentName']} ×${c['quantity']}',
                            subtitle: c['reason'] as String,
                            trailing: _toggle(_added.contains(c['componentId']), () => _addComponent(c)),
                          ),
                      ],
                    ),
                  ],
                  if (selfSupplied.isNotEmpty) ...[
                    const SectionCaption('Tự chuẩn bị'),
                    GroupedSection(
                      children: [
                        for (final s in selfSupplied)
                          GroupedRow(
                            title: '${s['itemName']} ×${s['quantity']}',
                            subtitle: s['reason'] as String,
                            trailing: _toggle(_added.contains('self:${s['itemName']}'), () => _addSelf(s)),
                          ),
                      ],
                    ),
                  ],
                  // Students are told nothing about stock, so parts the labs lack are left out.
                  if (hint == null && borrowable.isEmpty && selfSupplied.isEmpty)
                    const EmptyView('Chưa có gợi ý phù hợp', icon: CupertinoIcons.search),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Submit for Review" sheet, laid out like New Event in iOS Calendar: borrow period with inline
/// wheel date pickers, then a checklist of what the lecturer will see. Pops `true` once submitted.
/// When borrowed components come back: set by the semester of the class, students choose no dates.
final borrowDeadlineProvider = FutureProvider.autoDispose.family<Json, String>((ref, projectId) async {
  return await ref.watch(apiProvider).get('/api/projects/$projectId/borrow-deadline') as Json;
});

class _BorrowDeadline extends ConsumerWidget {
  const _BorrowDeadline({required this.projectId, this.supplementary = false});

  final String projectId;

  /// Also shows how many supplementary requests are left (the "Mượn thêm" screen).
  final bool supplementary;

  static const _soonDays = 14;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(borrowDeadlineProvider(projectId)).value;
    final rows = <Widget>[
      ValueRow(
        d == null ? 'Hạn trả' : 'Hạn trả · ${d['semesterCode']}',
        d == null ? '…' : formatDate(parseDate(d['dueDate'])),
      ),
    ];
    if (d != null && d['borrowCloseDate'] != null) {
      rows.add(ValueRow('Hạn gửi đơn mượn', formatDate(parseDate(d['borrowCloseDate']))));
    }
    if (supplementary && d != null && d['supplementaryMaxTimes'] != null) {
      final remaining = d['supplementaryRemainingCount'] as int? ?? 0;
      final max = d['supplementaryMaxTimes'] as int? ?? 0;
      Color? color;
      if (remaining == 0) color = AppColors.danger;
      rows.add(ValueRow('Lượt mượn thêm còn lại', '$remaining/$max', color: color));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionCaption('Thời hạn'),
        GroupedSection(children: rows),
        if (d != null) SectionFooter(_footer(d)),
      ],
    );
  }

  String _footer(Json d) {
    final daysLeft = d['daysLeft'] as int? ?? 0;
    final daysLeftToBorrow = d['daysLeftToBorrow'] as int? ?? daysLeft;
    final cutoff = d['cutoffDaysBeforeDue'] as int? ?? 0;
    if (daysLeft < 0) return 'Đã hết thời gian mượn của học kỳ ${d['semesterCode']}.';
    if (d['canBorrow'] == false) {
      if (daysLeftToBorrow < 0) {
        return 'Đã qua hạn gửi đơn mượn (trước hạn trả $cutoff ngày), không gửi đơn mới được nữa.';
      }
      return 'Học kỳ ${d['semesterCode']} không còn hoạt động nên không mượn được.';
    }
    if (supplementary && d['canSupplementaryBorrow'] == false) {
      return 'Nhóm đã dùng hết ${d['supplementaryMaxTimes']} lượt mượn thêm.';
    }
    if (daysLeftToBorrow <= _soonDays) {
      return 'Còn $daysLeftToBorrow ngày để gửi đơn mượn. Nhóm giữ linh kiện đến hạn trả, không có gia hạn.';
    }
    return 'Nhóm giữ linh kiện đến hạn trả. Không có gia hạn.';
  }
}

class SubmitProjectScreen extends ConsumerStatefulWidget {
  const SubmitProjectScreen({super.key, required this.project});

  final Project project;

  @override
  ConsumerState<SubmitProjectScreen> createState() => _SubmitProjectScreenState();
}

class _SubmitProjectScreenState extends ConsumerState<SubmitProjectScreen> {
  bool _sending = false;

  /// Starts as the project passed in; reloaded after the student fixes it in Edit Proposal.
  late Project _project = widget.project;

  // The API requires a description. Lab components can only be borrowed while the semester allows it;
  // a project that only uses its own items goes straight to the lecturer.
  bool get _hasDescription => (_project.description ?? '').trim().isNotEmpty;

  bool get _hasComponents => _project.components.isNotEmpty;

  bool get _canBorrow => ref.read(borrowDeadlineProvider(_project.id)).value?['canBorrow'] != false;

  bool get _canSubmit => _hasDescription && (!_hasComponents || _canBorrow) && !_sending;

  /// Opens Edit Proposal on top of this sheet, then reloads so the checklist reflects the fix.
  Future<void> _editProposal() async {
    await context.push('/projects/${_project.id}/edit');
    if (!mounted) return;
    ref.invalidate(projectDetailProvider(_project.id));
    try {
      final fresh = await ref.read(projectDetailProvider(_project.id).future);
      if (mounted) setState(() => _project = fresh);
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    }
  }

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() => _sending = true);
    final ok = await runAction(context, () async {
      await ref
          .read(apiProvider)
          .post(
            '/api/projects/${_project.id}/submit',
            body: const <String, dynamic>{},
          );
    }, success: 'Đã gửi project cho giảng viên duyệt');
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      HapticFeedback.mediumImpact();
      refreshProjectViews(ref, _project.id);
      closePage(context, true);
    }
  }

  Widget _check(IconData icon, Color color, String title, String subtitle, {VoidCallback? onTap}) => GroupedRow(
    leading: Icon(icon, color: color, size: 22),
    title: title,
    subtitle: subtitle,
    onTap: onTap,
  );

  @override
  Widget build(BuildContext context) {
    final p = _project;
    // Keeps the deadline loaded and rebuilds this page when it arrives.
    ref.watch(borrowDeadlineProvider(p.id));
    final components = p.components.fold<int>(0, (sum, c) => sum + c.quantity);
    final own = p.selfSuppliedItems.length;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 84,
        leading: CupertinoButton(
          padding: const EdgeInsets.only(left: 16),
          onPressed: () => closePage(context),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Hủy', style: AppText.body(color: AppColors.primary)),
          ),
        ),
        title: const Text('Gửi duyệt'),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.only(left: 8, right: 16),
            onPressed: _canSubmit ? _submit : null,
            child: _sending
                ? const CupertinoActivityIndicator()
                : Text(
                    'Nộp',
                    style: AppText.headline(color: _canSubmit ? AppColors.primary : const Color(0xFFC4C4C7)),
                  ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          Row(
            children: [
              const SettingsIcon(CupertinoIcons.folder_fill, AppColors.primary, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.headline()),
                    Text([p.teamName, p.classCode].whereType<String>().join(' · '), style: AppText.footnote()),
                  ],
                ),
              ),
            ],
          ),
          if (_hasComponents) ...[
            _BorrowDeadline(projectId: p.id),
            _BorrowPreview(projectId: p.id),
          ],
          const SectionCaption('Danh sách kiểm tra'),
          GroupedSection(
            dividerIndent: 50,
            children: [
              _hasDescription
                  ? _check(
                      CupertinoIcons.checkmark_circle_fill,
                      AppColors.success,
                      'Mô tả',
                      'Giảng viên sẽ đọc phần này đầu tiên.',
                    )
                  : _check(
                      CupertinoIcons.xmark_circle_fill,
                      AppColors.danger,
                      'Thiếu mô tả',
                      'Bấm để viết mô tả đề tài.',
                      onTap: _editProposal,
                    ),
              components > 0
                  ? _check(
                      CupertinoIcons.cube_box_fill,
                      AppColors.primary,
                      '$components món từ lab',
                      '${p.components.length} loại linh kiện cần mượn.',
                    )
                  : _check(
                      CupertinoIcons.info_circle_fill,
                      AppColors.neutral,
                      'Không mượn gì',
                      'Không cần nhận linh kiện. Bấm để thêm linh kiện của lab.',
                      onTap: _editProposal,
                    ),
              _check(
                CupertinoIcons.bag_fill,
                AppColors.neutral,
                own == 0 ? 'Không có đồ tự chuẩn bị' : '$own món tự chuẩn bị',
                'Những món nhóm tự mang.',
              ),
            ],
          ),
          const SectionFooter(
            'Giảng viên sẽ duyệt hoặc trả lại đề tài. Trong lúc chờ, bạn có thể rút đơn để sửa.',
          ),
        ],
      ),
    );
  }
}

/// What the lecturer needs on a project that the team does not: the next step for them, the team members
/// (from the class roster, which lecturers may read) and the review history.
class _LecturerPanel extends ConsumerWidget {
  const _LecturerPanel({required this.project});

  final Project project;

  String _when(String key) {
    final d = parseDate(project.json[key]);
    return d == null ? '—' : formatDateTime(d);
  }

  /// One line telling the lecturer whether something is waiting for them.
  (IconData, Color, String, String) _nextStep() {
    final p = project;
    if (p.status == 'Submitted') {
      return (CupertinoIcons.hourglass, AppColors.warning, 'Đang chờ bạn duyệt',
          'Duyệt hoặc từ chối bằng các nút bên dưới.');
    }
    if (p.borrowRequests.any((b) => b.status == 'Pending')) {
      return (CupertinoIcons.cart_badge_plus, AppColors.warning, 'Có đơn mượn thêm cần duyệt',
          'Đơn xin mượn thêm linh kiện. Duyệt hoặc từ chối bên dưới.');
    }
    if (p.finalStatus == 'Pending') {
      return (CupertinoIcons.checkmark_seal, AppColors.warning, 'Có bài cuối cần chấm',
          'Xem bài nộp rồi duyệt hoặc trả lại bên dưới.');
    }
    if (p.finalStatus == 'Accepted') {
      return (CupertinoIcons.checkmark_seal_fill, AppColors.success, 'Hoàn tất', 'Bài cuối đã được chấp nhận.');
    }
    if (p.status == 'Rejected') {
      return (CupertinoIcons.arrow_uturn_left, AppColors.danger, 'Đã trả lại cho nhóm',
          'Đang chờ nhóm sửa và gửi lại.');
    }
    if (p.status == 'Approved') {
      return (CupertinoIcons.time, AppColors.primary, 'Đang thực hiện',
          p.finalStatus == 'Returned'
              ? 'Bài cuối đã bị trả lại, đang chờ nhóm nộp lại.'
              : 'Đang chờ nhóm nộp bài cuối.');
    }
    return (CupertinoIcons.pencil, AppColors.neutral, 'Nháp', 'Nhóm chưa gửi đề tài.');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = project;
    final classId = p.json['classId'] as String?;
    final roster = classId == null ? null : ref.watch(classStudentsProvider(classId));
    final members = (roster?.value ?? []).where((s) => s['teamId'] == p.teamId).toList()
      ..sort((a, b) => (b['isTeamLeader'] == true ? 1 : 0) - (a['isTeamLeader'] == true ? 1 : 0));
    final (icon, color, title, text) = _nextStep();
    final onLoan = p.borrowRequests.where((b) => b.status == 'Borrowing' || b.status == 'Overdue').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        GroupedSection(children: [
          GroupedRow(leading: SettingsIcon(icon, color), title: title, subtitle: text),
        ]),
        SectionCaption(
          p.teamName ?? 'Nhóm',
          trailing: p.teamId == null
              ? null
              : CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  onPressed: () => context.push('/teams/${p.teamId}'),
                  child: Text('Xem', style: AppText.footnote(color: AppColors.primary)),
                ),
        ),
        GroupedSection(
          dividerIndent: 64,
          children: roster == null || roster.isLoading
              ? [const Padding(padding: EdgeInsets.all(16), child: CupertinoActivityIndicator())]
              : members.isEmpty
                  ? [Padding(padding: const EdgeInsets.all(16), child: Text('Không có thành viên.', style: AppText.subhead()))]
                  : [
                      for (final m in members)
                        GroupedRow(
                          leading: Avatar(name: m['fullName'] as String, url: m['avatarUrl'] as String?, radius: 18),
                          title: m['fullName'] as String,
                          subtitle: '${m['studentCode']} · ${m['email']}',
                          trailing: m['isTeamLeader'] == true ? const StatusBadge('Trưởng nhóm') : null,
                        ),
                    ],
        ),
        const SectionCaption('Lịch sử duyệt'),
        GroupedSection(children: [
          ValueRow('Ngày tạo', _when('createdAt')),
          ValueRow('Ngày nộp', _when('submittedAt')),
          ValueRow('Ngày duyệt', p.reviewedByName == null ? '—' : '${_when('reviewedAt')} · ${p.reviewedByName}'),
          ValueRow('Ngày nộp bài cuối', _when('finalSubmittedAt')),
          if (p.finalReviewedByName != null)
            ValueRow('Ngày chấm bài cuối', '${_when('finalReviewedAt')} · ${p.finalReviewedByName}'),
          ValueRow('Linh kiện đang mượn', onLoan == 0 ? 'Không có' : '$onLoan đơn'),
        ]),
      ],
    );
  }
}

/// One component of the request being approved: what the team asked for.
class _ApproveLine {
  _ApproveLine(this.componentId, this.name, this.unit, this.requested);

  final String componentId;
  final String name;
  final String unit;
  final int requested;
}

/// Lecturer approves a proposal or a supplementary borrow request, and may lower quantities (never raise them).
/// A lowered quantity needs a comment so the team knows why; 0 drops the component.
class ApproveProjectScreen extends ConsumerStatefulWidget {
  const ApproveProjectScreen({super.key, required this.project, required this.extra});

  final Project project;

  /// True for a supplementary borrow request of an approved project.
  final bool extra;

  @override
  ConsumerState<ApproveProjectScreen> createState() => _ApproveProjectScreenState();
}

class _ApproveProjectScreenState extends ConsumerState<ApproveProjectScreen> {
  final _comment = TextEditingController();
  final Map<String, int> _approved = {};
  List<_ApproveLine>? _lines;
  String? _loadError;
  String? _error;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _loadLines();
  }

  @override
  void dispose() {
    _comment.dispose();
    super.dispose();
  }

  /// A proposal shows its component list; a supplementary request shows the items of its pending borrow request.
  Future<void> _loadLines() async {
    final p = widget.project;
    final pending = p.borrowRequests.where((b) => b.status == 'Pending').firstOrNull;
    final byComponent = <String, _ApproveLine>{};
    void add(String id, String name, String unit, int quantity) {
      final current = byComponent[id];
      if (current == null) {
        byComponent[id] = _ApproveLine(id, name, unit, quantity);
      } else {
        byComponent[id] = _ApproveLine(id, name, unit, current.requested + quantity);
      }
    }

    try {
      if (pending != null) {
        final request = await ref.read(borrowDetailProvider(pending.id).future);
        for (final i in request.items) {
          add(i.componentId, i.componentName, i.unit, i.quantity);
        }
      } else if (!widget.extra) {
        for (final c in p.components) {
          add(c.componentId, c.componentName, c.unit, c.quantity);
        }
      }
      if (mounted) setState(() => _lines = byComponent.values.toList());
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    }
  }

  int _quantityOf(_ApproveLine line) => _approved[line.componentId] ?? line.requested;

  bool get _lowered => (_lines ?? const <_ApproveLine>[]).any((l) => _quantityOf(l) < l.requested);

  void _change(_ApproveLine line, int delta) {
    final next = _quantityOf(line) + delta;
    if (next < 0 || next > line.requested) return;
    setState(() {
      _approved[line.componentId] = next;
      _error = null;
    });
  }

  Future<void> _approve() async {
    final lines = _lines ?? const <_ApproveLine>[];
    final total = lines.fold<int>(0, (sum, l) => sum + _quantityOf(l));
    if (lines.isNotEmpty && total == 0) {
      setState(() => _error = 'Tổng số lượng duyệt phải lớn hơn 0. Nếu không duyệt linh kiện nào, hãy chọn Từ chối.');
      return;
    }
    final comment = _comment.text.trim();
    if (_lowered && comment.isEmpty) {
      setState(() => _error = 'Đã giảm số lượng thì phải ghi lý do cho nhóm ở ô nhận xét.');
      return;
    }
    final adjustments = [
      for (final l in lines)
        if (_quantityOf(l) < l.requested) {'componentId': l.componentId, 'quantity': _quantityOf(l)},
    ];
    setState(() {
      _sending = true;
      _error = null;
    });
    String success = 'Đã duyệt đơn mượn';
    if (widget.extra) success = 'Đã duyệt đơn mượn thêm';
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post(
        '/api/projects/${widget.project.id}/approve',
        body: {'comment': comment.isEmpty ? null : comment, 'adjustments': adjustments},
      );
    }, success: success);
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      HapticFeedback.mediumImpact();
      closePage(context, true);
    }
  }

  Widget _stepButton(IconData icon, VoidCallback? onPressed) => CupertinoButton(
        padding: const EdgeInsets.all(6),
        minimumSize: Size.zero,
        onPressed: onPressed,
        child: Icon(icon, size: 26, color: onPressed == null ? const Color(0xFFC4C4C7) : AppColors.primary),
      );

  @override
  Widget build(BuildContext context) {
    final p = widget.project;
    final lines = _lines;
    String title = 'Duyệt đề tài';
    if (widget.extra) title = 'Duyệt đơn mượn thêm';
    final canSend = lines != null && !_sending;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 84,
        leading: CupertinoButton(
          padding: const EdgeInsets.only(left: 16),
          onPressed: () => closePage(context),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Hủy', style: AppText.body(color: AppColors.primary)),
          ),
        ),
        title: Text(title),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.only(left: 8, right: 16),
            onPressed: canSend ? _approve : null,
            child: _sending
                ? const CupertinoActivityIndicator()
                : Text(
                    'Duyệt',
                    style: AppText.headline(color: canSend ? AppColors.primary : const Color(0xFFC4C4C7)),
                  ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          Text(p.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.headline()),
          Text([p.teamName, p.classCode].whereType<String>().join(' · '), style: AppText.footnote()),
          if (_loadError != null) ...[
            const SizedBox(height: 16),
            Text(_loadError!, style: AppText.body(color: AppColors.danger)),
          ] else if (lines == null) ...[
            const SizedBox(height: 40),
            const Center(child: CupertinoActivityIndicator()),
          ] else if (lines.isNotEmpty) ...[
            const SectionCaption('Số lượng duyệt'),
            GroupedSection(
              children: [
                for (final l in lines)
                  GroupedRow(
                    title: l.name,
                    subtitle: _quantityOf(l) < l.requested
                        ? 'Xin ${l.requested} ${l.unit} · duyệt ${_quantityOf(l)}'
                        : 'Xin ${l.requested} ${l.unit}',
                    chevron: false,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _stepButton(
                          CupertinoIcons.minus_circle,
                          _quantityOf(l) > 0 ? () => _change(l, -1) : null,
                        ),
                        SizedBox(
                          width: 32,
                          child: Text('${_quantityOf(l)}', textAlign: TextAlign.center, style: AppText.headline()),
                        ),
                        _stepButton(
                          CupertinoIcons.plus_circle,
                          _quantityOf(l) < l.requested ? () => _change(l, 1) : null,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SectionFooter('Chỉ giảm được, không tăng. Giảm về 0 là bỏ linh kiện đó khỏi đơn.'),
          ],
          SectionCaption(_lowered ? 'Nhận xét (bắt buộc khi giảm số lượng)' : 'Nhận xét (không bắt buộc)'),
          CupertinoTextField(
            controller: _comment,
            placeholder: 'Ghi chú cho nhóm',
            minLines: 2,
            maxLines: 5,
            padding: const EdgeInsets.all(12),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: AppText.footnote(color: AppColors.danger)),
          ],
        ],
      ),
    );
  }
}
