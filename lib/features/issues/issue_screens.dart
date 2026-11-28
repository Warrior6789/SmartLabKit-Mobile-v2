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
import '../notifications/notifications_screen.dart';

typedef IssueQuery = ({String? type, String? projectId});

/// First page of issue reports; [PagedList] loads the rest on scroll.
final issuesProvider = FutureProvider.autoDispose.family<Paged<IssueReport>, IssueQuery>((ref, q) {
  return _loadIssues(ref.watch(apiProvider), q, 1);
});

Future<Paged<IssueReport>> _loadIssues(ApiClient api, IssueQuery q, int page) {
  return api.getPaged(
    '/api/issue-reports',
    IssueReport.new,
    query: {'issueType': q.type, 'projectId': q.projectId},
    page: page,
    size: kPageSize,
  );
}

final issueDetailProvider = FutureProvider.autoDispose.family<IssueReport, String>((ref, id) async {
  return IssueReport(await ref.watch(apiProvider).get('/api/issue-reports/$id') as Json);
});

const issueTypes = ['Damaged', 'Burnt', 'Lost'];

IconData _typeIcon(String type) => switch (type) {
      'Burnt' => CupertinoIcons.flame_fill,
      'Lost' => CupertinoIcons.question,
      _ => CupertinoIcons.exclamationmark_triangle_fill,
    };

class IssueListScreen extends ConsumerStatefulWidget {
  const IssueListScreen({super.key, this.mine = false, this.readOnly = false});

  /// Student: the issues on units their team borrowed (the API limits them). Lab Staff: those of their labs.
  final bool mine;

  /// Inventory manager: every lab's issues, opened as a page and only to look at.
  final bool readOnly;

  @override
  ConsumerState<IssueListScreen> createState() => _IssueListScreenState();
}

class _IssueListScreenState extends ConsumerState<IssueListScreen> {
  String? _type;

  bool get _pushed => widget.mine || widget.readOnly;

  @override
  Widget build(BuildContext context) {
    final query = (type: _type, projectId: null);
    final value = ref.watch(issuesProvider(query));
    final filters = FilterBar(
      labels: const ['All', ...issueTypes],
      selected: _type ?? 'All',
      onSelected: (s) => setState(() => _type = s == 'All' ? null : s),
    );

    return Scaffold(
      // Lab Staff tab: filters and bell share the top row. Others: pushed page with a title.
      appBar: _pushed ? AppBar(title: const Text('Sự cố thiết bị')) : null,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (_pushed)
              filters
            else
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 4),
                child: Row(children: [
                  Expanded(child: filters),
                  IconButton(
                    tooltip: 'Ghi nhận sự cố',
                    onPressed: () => context.push('/issues/new'),
                    icon: const Icon(CupertinoIcons.add),
                  ),
                  // Lab Staff: summary of the issues in their labs.
                  if (ref.watch(sessionProvider).user?.can(Permissions.reportView) ?? false)
                    IconButton(
                      tooltip: 'Báo cáo sự cố',
                      onPressed: () => context.push('/reports/issues'),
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
                      EmptyView('Không có sự cố', icon: CupertinoIcons.checkmark_shield),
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
                      if (widget.mine)
                        const SectionFooter(
                          'Thiết bị hỏng thì mang tới lab đã mượn (mất thì báo nhân viên lab) để được kiểm tra, '
                          'ghi nhận và đổi thiết bị khác nếu còn.',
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
        viLabel(issue.issueType),
        if (issue.itemCode != null) issue.itemCode!,
        if (issue.borrowRequestCode != null) '#${issue.borrowRequestCode}' else 'Trong tủ',
        if (showReporter && issue.requesterName != null) issue.requesterName!,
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
                    ValueRow('Vị trí', locationLabel(item['roomCode'] as String?, item['cabinetCode'] as String?)),
                  ValueRow('Người ghi nhận', issue.reportedByName ?? '—'),
                  ValueRow('Thời gian', formatDateTime(issue.createdAt)),
                  if (borrow != null) ValueRow('Đơn mượn', '#${borrow['borrowRequestCode']}'),
                  if (borrow?['requesterFullName'] != null) ValueRow('Người mượn', borrow!['requesterFullName'] as String),
                  // Lab staff record and confirm in one step, so the handler is only shown when it is someone else.
                  if (issue.resolvedByName != null && issue.resolvedByName != issue.reportedByName) ...[
                    ValueRow('Người xử lý', issue.resolvedByName!),
                    if (issue.resolvedAt != null) ValueRow('Thời gian xử lý', formatDateTime(issue.resolvedAt)),
                  ],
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

/// Units of a project's loans that broke, burnt or got lost, for its lecturer. Nothing is shown when there are none.
class ProjectIssuesSection extends ConsumerWidget {
  const ProjectIssuesSection({super.key, required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(issuesProvider((type: null, projectId: projectId))).value;
    if (page == null || page.items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCaption('Sự cố linh kiện', trailing: Text('${page.totalCount}', style: AppText.footnote())),
        GroupedSection(
          dividerIndent: 72,
          children: [for (final i in page.items) _IssueRow(i, showReporter: false)],
        ),
        if (page.totalCount > page.items.length)
          SectionFooter('Đang hiện ${page.items.length} sự cố mới nhất.'),
      ],
    );
  }
}
