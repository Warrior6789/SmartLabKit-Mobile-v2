import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';

typedef IssueQuery = ({bool mine, String? status});

/// First page of issue reports; [PagedList] loads the rest on scroll.
final issuesProvider = FutureProvider.autoDispose.family<Paged<IssueReport>, IssueQuery>((ref, q) {
  return _loadIssues(ref.watch(apiProvider), q, 1);
});

Future<Paged<IssueReport>> _loadIssues(ApiClient api, IssueQuery q, int page) {
  return api.getPaged(
    '/api/issue-reports',
    IssueReport.new,
    query: {'mine': q.mine ? true : null, 'status': q.status},
    page: page,
    size: kPageSize,
  );
}

final issueDetailProvider = FutureProvider.autoDispose.family<IssueReport, String>((ref, id) async {
  return IssueReport(await ref.watch(apiProvider).get('/api/issue-reports/$id') as Json);
});

const issueStatuses = ['Open', 'Confirmed', 'Rejected', 'Cancelled'];

IconData _typeIcon(String type) => switch (type) {
      'Burnt' => CupertinoIcons.flame_fill,
      'Lost' => CupertinoIcons.question,
      _ => CupertinoIcons.exclamationmark_triangle_fill,
    };

class IssueListScreen extends ConsumerStatefulWidget {
  const IssueListScreen({super.key, required this.mine});

  final bool mine;

  @override
  ConsumerState<IssueListScreen> createState() => _IssueListScreenState();
}

class _IssueListScreenState extends ConsumerState<IssueListScreen> {
  String? _status;

  @override
  void initState() {
    super.initState();
    if (!widget.mine) _status = 'Open';
  }

  @override
  Widget build(BuildContext context) {
    final query = (mine: widget.mine, status: _status);
    final value = ref.watch(issuesProvider(query));
    final filters = FilterBar(
      labels: const ['All', ...issueStatuses],
      selected: _status ?? 'All',
      onSelected: (s) => setState(() => _status = s == 'All' ? null : s),
    );

    return Scaffold(
      // Lab Staff tab: filters and bell share the top row. Student: pushed page with a title.
      appBar: widget.mine ? AppBar(title: const Text('Báo cáo sự cố của tôi')) : null,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (widget.mine)
              filters
            else
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 4),
                child: Row(children: [
                  Expanded(child: filters),
                  // Lab Staff: summary of the issues in their labs.
                  if (ref.watch(sessionProvider).user?.can(Permissions.reportView) ?? false)
                    IconButton(
                      tooltip: 'Báo cáo sự cố',
                      onPressed: () async {
                        // The report's "Chưa xử lý" tile comes back with 'Open': show the open issues.
                        final status = await context.push<String>('/reports/issues');
                        if (status != null && mounted) setState(() => _status = status);
                      },
                      icon: const Icon(CupertinoIcons.chart_pie),
                    ),
                  const NotificationBell(),
                ]),
              ),
            Expanded(
              child: AsyncBody<Paged<IssueReport>>(
                value: value,
                onRefresh: () async => ref.invalidate(issuesProvider(query)),
                builder: (page) {
                  if (page.items.isEmpty) {
                    return ListView(children: const [
                      SizedBox(height: 60),
                      EmptyView('Không có báo cáo sự cố', icon: CupertinoIcons.checkmark_shield),
                    ]);
                  }
                  return PagedList<IssueReport>(
                    firstPage: page,
                    loadPage: (p) => _loadIssues(ref.read(apiProvider), query, p),
                    build: (items) => [
                      GroupedSection(
                        dividerIndent: 72,
                        children: [for (final i in items) _IssueRow(i, showReporter: !widget.mine)],
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IssueRow extends StatelessWidget {
  const _IssueRow(this.issue, {required this.showReporter});

  final IssueReport issue;
  final bool showReporter;

  @override
  Widget build(BuildContext context) {
    final color = StatusBadge.colorOf(issue.issueType);
    return GroupedRow(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 44,
          height: 44,
          child: issue.imageUrl == null
              ? ColoredBox(color: color, child: Icon(_typeIcon(issue.issueType), color: Colors.white, size: 22))
              : Image.network(issue.imageUrl!, fit: BoxFit.cover),
        ),
      ),
      title: issue.componentName ?? issue.itemCode ?? 'Không rõ món',
      subtitle: [
        issue.issueType,
        if (issue.itemCode != null) issue.itemCode!,
        if (showReporter && issue.reportedByName != null) issue.reportedByName!,
        timeAgo(issue.createdAt),
      ].join(' · '),
      trailing: StatusBadge(issue.status),
      onTap: () => context.push('/issues/${issue.id}'),
    );
  }
}

class IssueDetailScreen extends ConsumerWidget {
  const IssueDetailScreen({super.key, required this.id});

  final String id;

  Future<void> _resolve(BuildContext context, WidgetRef ref, String result) async {
    final note = await askText(context,
        title: result == 'Confirmed' ? 'Xác nhận sự cố' : 'Từ chối sự cố',
        label: 'Ghi chú xử lý${result == 'Confirmed' ? ' (không bắt buộc)' : ''}',
        required: result == 'Rejected',
        confirm: result == 'Confirmed' ? 'Xác nhận' : 'Từ chối');
    if (note == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/issue-reports/$id/resolve',
          body: {'result': result, 'note': note.isEmpty ? null : note});
    }, success: result == 'Confirmed' ? 'Đã xác nhận sự cố' : 'Đã bác bỏ báo cáo');
    if (ok) {
      ref.invalidate(issueDetailProvider(id));
      ref.invalidate(issuesProvider);
      // Resolved: nothing left to do here, back to the Issues list.
      if (context.mounted) closePage(context);
    }
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final sure = await confirmAction(context, 'Hủy báo cáo sự cố này?', confirm: 'Hủy báo cáo');
    if (!sure || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/issue-reports/$id/cancel');
    }, success: 'Đã huỷ báo cáo');
    if (ok) {
      ref.invalidate(issueDetailProvider(id));
      ref.invalidate(issuesProvider);
      if (context.mounted) closePage(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final value = ref.watch(issueDetailProvider(id));
    final issue = value.value;
    final canResolve = issue != null &&
        issue.status == 'Open' &&
        user.can(Permissions.issueResolve) &&
        (user.hasRole(Roles.labStaff) || user.hasRole(Roles.admin));
    final canCancel = issue != null && issue.status == 'Open' && issue.json['reportedById'] == user.userId;
    // A unit still on loan is confirmed when it comes back: the API refuses a direct Confirm for it.
    final loanRequestId = issue?.borrowContext?['borrowRequestId'] as String?;

    return Scaffold(
      appBar: AppBar(title: const Text('Báo cáo sự cố')),
      bottomNavigationBar: canResolve
          ? BottomActions([
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  backgroundColor: AppColors.danger.withValues(alpha: 0.1),
                ),
                onPressed: () => _resolve(context, ref, 'Rejected'),
                child: const Text('Từ chối'),
              ),
              if (loanRequestId != null)
                FilledButton(
                  onPressed: () async {
                    await context.push('/staff/borrow/$loanRequestId');
                    ref.invalidate(issueDetailProvider(id));
                  },
                  child: const Text('Kiểm tra khi nhận trả'),
                )
              else
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.success),
                  onPressed: () => _resolve(context, ref, 'Confirmed'),
                  child: const Text('Xác nhận'),
                ),
            ])
          : null,
      body: AsyncBody<IssueReport>(
        value: value,
        onRefresh: () async => ref.invalidate(issueDetailProvider(id)),
        builder: (issue) {
          final item = issue.item;
          final borrow = issue.borrowContext;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Row(children: [StatusBadge(issue.issueType), const SizedBox(width: 8), StatusBadge(issue.status)]),
              const SizedBox(height: 8),
              Text(issue.componentName ?? 'Không rõ linh kiện', style: AppText.title().copyWith(fontSize: 24)),
              if (issue.imageUrl != null) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Image.network(issue.imageUrl!, height: 220, fit: BoxFit.cover),
                ),
              ],
              const SectionCaption('Mô tả'),
              GroupedSection(children: [
                Padding(padding: const EdgeInsets.all(16), child: Text(issue.description, style: AppText.body())),
              ]),
              const SectionCaption('Chi tiết'),
              GroupedSection(
                children: [
                  if (issue.itemCode != null) ValueRow('Thiết bị', issue.itemCode!),
                  if (item?['serialNumber'] != null) ValueRow('Số serial', item!['serialNumber'] as String),
                  if (item != null)
                    ValueRow('Vị trí', [item['roomCode'], item['cabinetCode']].whereType<String>().join(' · ')),
                  ValueRow('Người báo', issue.reportedByName ?? '—'),
                  ValueRow('Thời gian báo', formatDateTime(issue.createdAt)),
                  if (borrow != null) ValueRow('Đơn mượn', '#${borrow['borrowRequestCode']}'),
                  if (borrow?['requesterFullName'] != null) ValueRow('Người mượn', borrow!['requesterFullName'] as String),
                  if (issue.resolvedByName != null) ValueRow('Người xử lý', issue.resolvedByName!),
                  if (issue.resolvedAt != null) ValueRow('Thời gian xử lý', formatDateTime(issue.resolvedAt)),
                ],
              ),
              if (canResolve && loanRequestId != null)
                const SectionFooter(
                  'Thiết bị vẫn đang được mượn. Hãy kiểm tra khi nhận lại: màn nhận trả sẽ ghi nhận '
                  'hư hỏng hoặc mất. Từ chối nếu báo cáo sai.',
                ),
              if (canCancel) ...[
                const SizedBox(height: 16),
                GroupedSection(children: [
                  GroupedRow(
                    title: 'Hủy báo cáo',
                    titleColor: AppColors.danger,
                    chevron: false,
                    onTap: () => _cancel(context, ref),
                  ),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Report a problem with one borrowed unit. [item] comes from a borrow request.
class NewIssueReportScreen extends ConsumerStatefulWidget {
  const NewIssueReportScreen({super.key, required this.item});

  final BorrowItem item;

  @override
  ConsumerState<NewIssueReportScreen> createState() => _NewIssueReportScreenState();
}

class _NewIssueReportScreenState extends ConsumerState<NewIssueReportScreen> {
  String _type = 'Damaged';
  final _description = TextEditingController();
  XFile? _photo;
  bool _saving = false;
  ApiException? _error;

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    final file = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 85);
    if (file != null) setState(() => _photo = file);
  }

  Future<void> _submit() async {
    if (_description.text.trim().isEmpty) {
      setState(() => _error = ApiException('Nhập mô tả sự cố'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final form = FormData.fromMap({
        'componentItemId': widget.item.componentItemId,
        'issueType': _type,
        'description': _description.text.trim(),
        if (_photo != null) 'image': MultipartFile.fromBytes(await _photo!.readAsBytes(), filename: _photo!.name),
      });
      await ref.read(apiProvider).post('/api/issue-reports', body: form);
      if (!mounted) return;
      showMessage(context, 'Đã gửi báo cáo sự cố cho Lab Staff');
      ref.invalidate(issuesProvider);
      context.pop();
    } on ApiException catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return Scaffold(
      appBar: AppBar(title: const Text('Báo sự cố')),
      bottomNavigationBar: BottomActions([
        FilledButton(onPressed: _saving ? null : _submit, child: const Text('Gửi nhân viên lab')),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          GroupedSection(children: [
            GroupedRow(
              leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
              title: item.componentName,
              subtitle: ['Thiết bị ${item.itemCode}', if (item.serialNumber != null) 'Serial ${item.serialNumber}'].join(' · '),
            ),
          ]),
          const SectionCaption('Loại sự cố'),
          CupertinoSlidingSegmentedControl<String>(
            groupValue: _type,
            onValueChanged: (v) {
              if (v != null) setState(() => _type = v);
            },
            children: const {
              'Burnt': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Cháy')),
              'Damaged': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Hư hỏng')),
              'Lost': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Mất')),
            },
          ),
          const SectionCaption('Mô tả'),
          TextField(
            controller: _description,
            maxLines: 4,
            maxLength: 1000,
            decoration: InputDecoration(
              hintText: 'Chuyện gì đã xảy ra? Chân hoặc bộ phận nào bị ảnh hưởng?',
              errorText: _error?.fieldError('description'),
            ),
          ),
          const SectionCaption('Ảnh (không bắt buộc)'),
          if (_photo == null)
            GroupedSection(
              dividerIndent: 58,
              children: [
                GroupedRow(
                  leading: const SettingsIcon(CupertinoIcons.camera_fill, AppColors.primary),
                  title: 'Chụp ảnh',
                  titleColor: AppColors.primary,
                  onTap: () => _pick(ImageSource.camera),
                ),
                GroupedRow(
                  leading: const SettingsIcon(CupertinoIcons.photo_fill, AppColors.indigo),
                  title: 'Chọn từ thư viện',
                  titleColor: AppColors.primary,
                  onTap: () => _pick(ImageSource.gallery),
                ),
              ],
            )
          else
            GroupedSection(children: [
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.photo_fill, AppColors.success),
                title: _photo!.name,
                trailing: CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                  onPressed: () => setState(() => _photo = null),
                  child: const Icon(CupertinoIcons.xmark_circle_fill, color: Color(0xFFC7C7CC)),
                ),
              ),
            ]),
          if (_error != null && _error!.errors.isEmpty) ...[
            const SizedBox(height: 12),
            Text(_error!.message, style: AppText.subhead(color: AppColors.danger)),
          ],
        ],
      ),
    );
  }
}
