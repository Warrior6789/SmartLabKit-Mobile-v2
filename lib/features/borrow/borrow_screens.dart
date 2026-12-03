import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../projects/project_screens.dart';
import '../notifications/notifications_screen.dart';
import 'return_slip_screens.dart';

typedef BorrowQuery = ({String? status, bool overdue});

/// First page of the student's requests; [PagedList] loads the rest on scroll.
final myBorrowsProvider = FutureProvider.autoDispose.family<Paged<BorrowRequest>, BorrowQuery>((ref, q) {
  return loadMyBorrows(ref.watch(apiProvider), q, 1);
});

Future<Paged<BorrowRequest>> loadMyBorrows(ApiClient api, BorrowQuery q, int page) {
  return api.getPaged(
    '/api/borrow-requests/my',
    BorrowRequest.new,
    query: {'status': q.status, 'overdue': q.overdue ? true : null},
    page: page,
    size: kPageSize,
  );
}

final borrowDetailProvider = FutureProvider.autoDispose.family<BorrowRequest, String>((ref, id) async {
  return BorrowRequest(await ref.watch(apiProvider).get('/api/borrow-requests/$id') as Json);
});

/// The three views of the student's requests. Active and History are split on the client from one list.
enum _BorrowView { active, overdue, history }

const _finished = {'Returned', 'Cancelled', 'Rejected'};

Color _statusColor(BorrowRequest r) => StatusBadge.colorOf(r.displayStatus);

IconData _statusIcon(BorrowRequest r) => switch (r.displayStatus) {
  'Awaiting lecturer' || 'Awaiting lab' => CupertinoIcons.hourglass,
  'Ready' => CupertinoIcons.hand_raised_fill,
  'Borrowing' => CupertinoIcons.cube_box_fill,
  'Overdue' => CupertinoIcons.exclamationmark_triangle_fill,
  'Returned' => CupertinoIcons.checkmark_alt,
  _ => CupertinoIcons.xmark,
};

class MyBorrowsScreen extends ConsumerStatefulWidget {
  const MyBorrowsScreen({super.key});

  @override
  ConsumerState<MyBorrowsScreen> createState() => _MyBorrowsScreenState();
}

class _MyBorrowsScreenState extends ConsumerState<MyBorrowsScreen> {
  _BorrowView _view = _BorrowView.active;

  BorrowQuery get _query =>
      _view == _BorrowView.overdue ? (status: null, overdue: true) : (status: null, overdue: false);

  Widget _viewSwitch() => CupertinoSlidingSegmentedControl<_BorrowView>(
        groupValue: _view,
        onValueChanged: (v) {
          if (v != null) setState(() => _view = v);
        },
        children: const {
          _BorrowView.active: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Đang xử lý')),
          _BorrowView.overdue: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Quá hạn')),
          _BorrowView.history: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Lịch sử')),
        },
      );

  @override
  Widget build(BuildContext context) {
    final query = _query;
    final value = ref.watch(myBorrowsProvider(query));

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 4, 6),
              child: Row(
                children: [
                  Expanded(child: _viewSwitch()),
                  IconButton(
                    tooltip: 'Sự cố thiết bị',
                    onPressed: () => context.push('/issues/mine'),
                    icon: const Icon(CupertinoIcons.doc_text),
                  ),
                  const NotificationBell(),
                ],
              ),
            ),
            Expanded(
              child: AsyncBody<Paged<BorrowRequest>>(
                value: value,
                onRefresh: () async => ref.invalidate(myBorrowsProvider(query)),
                builder: (page) {
                  final api = ref.read(apiProvider);
                  return PagedList<BorrowRequest>(
                    firstPage: page,
                    loadPage: (p) => loadMyBorrows(api, query, p),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    // Active / History are split on the client, so later pages may still add rows.
                    build: (all) => _rows(all),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _rows(List<BorrowRequest> all) {
    final items = switch (_view) {
      _BorrowView.active => all.where((r) => !_finished.contains(r.status)).toList(),
      _BorrowView.overdue => all,
      _BorrowView.history => all.where((r) => _finished.contains(r.status)).toList(),
    };
    if (items.isEmpty) {
      return [
        const SizedBox(height: 60),
        EmptyView(
          switch (_view) {
            _BorrowView.active => 'Chưa mượn gì.\nĐơn mượn được tạo khi đề tài được duyệt.',
            _BorrowView.overdue => 'Không có đơn quá hạn. Tốt lắm!',
            _BorrowView.history => 'Đơn đã trả và đã hủy sẽ hiện ở đây.',
          },
          icon: _view == _BorrowView.overdue ? CupertinoIcons.checkmark_seal : CupertinoIcons.cube_box,
        ),
      ];
    }
    return [GroupedSection(dividerIndent: 58, children: [for (final r in items) BorrowCard(r)])];
  }
}

/// One borrow request as a grouped-list row (status icon, title, code · items · due, badge).
/// Also used inside a plain white box by the Lab Staff queue.
class BorrowCard extends StatelessWidget {
  const BorrowCard(this.r, {super.key, this.showRequester = false, this.onTap});

  final BorrowRequest r;
  final bool showRequester;

  /// Defaults to the student's borrow detail page.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // Rounded so it also looks right standing alone (staff queue); inside a GroupedSection the
    // section is white too, so the corners do not show.
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: GroupedRow(
        leading: SettingsIcon(_statusIcon(r), _statusColor(r)),
        title: showRequester ? r.requesterName : (r.projectTitle ?? '#${r.requestCode}'),
        subtitle:
            '#${r.requestCode} · ${r.itemCount} linh kiện · Hạn ${formatDate(r.dueDate)}',
        trailing: r.isSupplementary
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [const SupplementaryTag(), const SizedBox(height: 4), StatusBadge(r.displayStatus)],
              )
            : StatusBadge(r.displayStatus),
        onTap: onTap ?? () => context.push('/borrow/${r.id}'),
      ),
    );
  }
}

/// Small amber "Mượn thêm" tag, so a supplementary request is not mistaken for the project's first one.
class SupplementaryTag extends StatelessWidget {
  const SupplementaryTag({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(10)),
      child: Text('Mượn thêm', style: AppText.footnote(color: const Color(0xFFB45309), weight: FontWeight.w600)),
    );
  }
}

/// Builds extra action buttons for a borrow request (used by Lab Staff screens).
typedef BorrowActionsBuilder = List<Widget> Function(BuildContext context, WidgetRef ref, BorrowRequest r);

class BorrowDetailScreen extends ConsumerWidget {
  const BorrowDetailScreen({super.key, required this.id, this.staffActions});

  final String id;
  final BorrowActionsBuilder? staffActions;

  Future<void> _removePhoto(BuildContext context, WidgetRef ref, HandoverPhoto photo) async {
    if (!await confirmAction(context, 'Gỡ ảnh này khỏi đơn?')) return;
    if (!context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).delete('/api/borrow-requests/$id/photos/${photo.id}');
    }, success: 'Đã gỡ ảnh');
    if (ok) ref.invalidate(borrowDetailProvider(id));
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final reason = await askText(
      context,
      title: 'Hủy đơn này?',
      label: 'Lý do (không bắt buộc)',
      required: false,
      confirm: 'Hủy đơn',
    );
    if (reason == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref
          .read(apiProvider)
          .post('/api/borrow-requests/$id/cancel', body: {'reason': reason.isEmpty ? null : reason});
    }, success: 'Đã huỷ đơn mượn');
    if (ok) {
      ref.invalidate(borrowDetailProvider(id));
      ref.invalidate(myBorrowsProvider);
    }
  }

  Future<void> _createReturnSlip(BuildContext context, WidgetRef ref, BorrowRequest r) async {
    final slipId = await Navigator.of(context).push<String>(
      CupertinoPageRoute(builder: (_) => CreateReturnSlipScreen(request: r)),
    );
    ref.invalidate(borrowDetailProvider(id));
    if (slipId != null && context.mounted) await context.push('/return-slips/$slipId');
    ref.invalidate(borrowDetailProvider(id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(borrowDetailProvider(id));
    final user = ref.watch(sessionProvider).user!;
    final isStudent = user.area == AppArea.student;
    final loaded = value.value;

    return Scaffold(
      appBar: AppBar(
        title: Text(loaded == null ? 'Đơn mượn' : '#${loaded.requestCode}'),
        actions: [
          if (loaded != null && isStudent && loaded.canCancel)
            MoreMenu([MenuAction('Hủy đơn', CupertinoIcons.xmark, () => _cancel(context, ref), danger: true)]),
        ],
      ),
      body: AsyncBody<BorrowRequest>(
        value: value,
        onRefresh: () async => ref.invalidate(borrowDetailProvider(id)),
        builder: (r) {
          final purpose = (r.purpose ?? '').trim();
          final overdue = r.displayStatus == 'Overdue';
          final handedOver = r.items
              .map((i) => i.issuedAt)
              .nonNulls
              .fold<DateTime?>(null, (first, d) => first == null || d.isBefore(first) ? d : first);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Row(
                children: [
                  SettingsIcon(_statusIcon(r), _statusColor(r), size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isStudent ? (r.projectTitle ?? 'Đơn mượn') : r.requesterName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.title(),
                        ),
                        Text('#${r.requestCode}', style: AppText.footnote()),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusBadge(r.displayStatus),
                ],
              ),
              const SectionCaption('Chi tiết'),
              GroupedSection(
                children: [
                  if (!isStudent) ValueRow('Sinh viên', [r.studentCode, r.classCode].whereType<String>().join(' · ')),
                  // The lab is chosen again when the request is approved.
                  ValueRow('Lab nhận linh kiện', r.status == 'Pending' ? 'Xác định khi được duyệt' : r.labLabel),
                  ValueRow('Ngày gửi đơn', formatDate(r.requestDate)),
                  if (r.status == 'Ready' && r.borrowDate != null) ValueRow('Hẹn nhận', formatDate(r.borrowDate)),
                  if (handedOver != null) ValueRow('Ngày nhận linh kiện', formatDateTime(handedOver)),
                  ValueRow('Hạn trả', formatDate(r.dueDate), color: overdue ? AppColors.danger : null),
                  if (r.returnedAt != null) ValueRow('Ngày trả', formatDateTime(r.returnedAt)),
                  if (r.rejectReason != null) ValueRow('Lý do', r.rejectReason!),
                ],
              ),
              SectionCaption('Danh sách linh kiện', trailing: Text('${r.items.length}', style: AppText.footnote())),
              GroupedSection(
                children: [
                  for (final item in r.items)
                    _ItemRow(
                      item,
                      onReport: staffActions != null && r.isActiveLoan && item.status == 'Issued' && item.itemCode != null
                          ? () async {
                              await context.push('/issues/new', extra: item.itemCode);
                              ref.invalidate(borrowDetailProvider(id));
                            }
                          : null,
                    ),
                ],
              ),
              if (isStudent && r.canCreateReturnSlip && r.returnableItems.isNotEmpty) ...[
                const SizedBox(height: 16),
                FilledButton(onPressed: () => _createReturnSlip(context, ref, r), child: const Text('Trả linh kiện')),
              ],
              if (isStudent && r.canCreateReturnSlip && r.projectId != null)
                _BorrowMoreButton(projectId: r.projectId!),
              if (r.returnSlips.isNotEmpty) ...[
                const SectionCaption('Phiếu trả'),
                GroupedSection(
                  children: [
                    for (final s in r.returnSlips)
                      GroupedRow(
                        title: s['slipCode'] as String,
                        subtitle: '${s['itemCount']} linh kiện',
                        trailing: statusText(slipStatusText(s['status'] as String, parseDate(s['appointmentDate']))),
                        onTap: () async {
                          await context.push('/return-slips/${s['returnSlipId']}');
                          ref.invalidate(borrowDetailProvider(id));
                        },
                      ),
                  ],
                ),
              ],
              if (isStudent && r.isActiveLoan)
                SectionFooter('Thiết bị hỏng hoặc mất? Mang tới ${r.labLabel} (mất thì báo nhân viên lab) để được ghi nhận.')
              else if (staffActions != null && r.isActiveLoan)
                const SectionFooter('Bấm ⚠ cạnh thiết bị để ghi nhận hỏng, cháy hoặc mất và đổi thiết bị khác.'),
              if (purpose.isNotEmpty) ...[
                const SectionCaption('Mục đích'),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
                  child: Text(purpose, style: AppText.body()),
                ),
              ],
              if (r.approvals.isNotEmpty || r.extensions.isNotEmpty) ...[
                const SectionCaption('Lịch sử'),
                GroupedSection(
                  children: [
                    for (final a in r.approvals)
                      GroupedRow(
                        title: a.approverName,
                        subtitle: [if (a.decidedAt != null) formatDateTime(a.decidedAt), ?a.comment].join(' · '),
                        trailing: StatusBadge(a.status),
                      ),
                    for (final e in r.extensions)
                      GroupedRow(
                        title: 'Gia hạn đến ${formatDate(e.newDueDate)}',
                        subtitle: [e.reason, ?e.reviewComment].join(' · '),
                        trailing: StatusBadge(e.status),
                      ),
                  ],
                ),
              ],
              for (final group in const [('Issue', 'Ảnh lúc giao linh kiện'), ('Return', 'Ảnh lúc trả linh kiện')])
                if (r.photos.any((p) => p.photoType == group.$1)) ...[
                  SectionCaption(group.$2,
                      trailing: Text('${r.photos.where((p) => p.photoType == group.$1).length}', style: AppText.footnote())),
                  SizedBox(
                    height: 96,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final p in r.photos.where((p) => p.photoType == group.$1))
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Stack(
                              children: [
                                GestureDetector(
                                  onTap: () => _showPhoto(context, p.photoUrl),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(AppRadius.md),
                                    child: Image.network(p.photoUrl, width: 128, height: 96, fit: BoxFit.cover),
                                  ),
                                ),
                                // Lab staff drop a photo that is not used yet: an issue photo before the hand-over,
                                // a return photo while the loan is open (the server refuses one already used).
                                if (staffActions != null &&
                                    ((p.photoType == 'Issue' && r.status == 'Ready') || (p.photoType == 'Return' && r.isActiveLoan)))
                                  Positioned(
                                    top: 4,
                                    right: 4,
                                    child: GestureDetector(
                                      onTap: () => _removePhoto(context, ref, p),
                                      child: Container(
                                        padding: const EdgeInsets.all(4),
                                        decoration: const BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
                                        child: const Icon(CupertinoIcons.xmark, color: Colors.white, size: 14),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              if (staffActions != null) ...[const SizedBox(height: 20), ...staffActions!(context, ref, r)],
            ],
          );
        },
      ),
    );
  }
}

/// Full-screen photo, pinch to zoom, tap to close.
void _showPhoto(BuildContext context, String url) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (dialog) => GestureDetector(
      onTap: () => Navigator.pop(dialog),
      child: InteractiveViewer(child: Center(child: Image.network(url))),
    ),
  );
}

class _ItemRow extends StatelessWidget {
  const _ItemRow(this.item, {this.onReport});

  final BorrowItem item;
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context) {
    final details = <String>[
      if (item.isConsumable) '${item.quantity} ${item.unit}' else item.itemCode ?? item.componentCode,
      if (item.returnCondition != null) 'đã trả: ${viLabel(item.returnCondition!)}',
    ];
    return GroupedRow(
      title: item.componentName,
      subtitle: details.join(' · '),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Pending here means not handed over yet: the request itself is already approved.
          StatusBadge(item.status == 'Pending' ? 'Chờ giao' : item.status),
          if (onReport != null)
            CupertinoButton(
              padding: const EdgeInsets.only(left: 8),
              minimumSize: const Size(32, 32),
              onPressed: onReport,
              child: const Icon(CupertinoIcons.exclamationmark_triangle, color: AppColors.danger, size: 20),
            ),
        ],
      ),
    );
  }
}

/// "Mượn thêm linh kiện" under a loan of a project, while the project is approved, not handed in and has no
/// supplementary request waiting (the server also checks that the user leads the team).
class _BorrowMoreButton extends ConsumerWidget {
  const _BorrowMoreButton({required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(projectDetailProvider(projectId)).value;
    if (p == null || p.status != 'Approved' || p.finalLocked) return const SizedBox.shrink();
    final waiting = p.borrowRequests.any((b) => b.status == 'Pending');
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: OutlinedButton.icon(
        icon: const Icon(CupertinoIcons.cart_badge_plus, size: 18),
        label: Text(waiting ? 'Đang có đơn mượn thêm chờ duyệt' : 'Mượn thêm linh kiện'),
        onPressed: waiting
            ? null
            : () async {
                await context.push('/projects/$projectId/borrow-more');
                ref.invalidate(projectDetailProvider(projectId));
              },
      ),
    );
  }
}
