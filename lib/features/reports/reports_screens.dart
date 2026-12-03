import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/charts.dart';
import '../../core/widgets/common.dart';
import 'class_usage_chart.dart';

/// A report period as sent to the API (UTC ISO strings) plus its label for titles.
typedef ReportRange = ({String from, String to, String label});

Map<String, dynamic> _rangeQuery(ReportRange r) => {'fromDate': r.from, 'toDate': r.to};

Widget _emptyList(String text, IconData icon) => ListView(children: [const SizedBox(height: 60), EmptyView(text, icon: icon)]);

const _periods = {'7 days': 7, '30 days': 30, '90 days': 90, '1 year': 365};

typedef _Period = ({String from, String to});

final borrowSummaryProvider = FutureProvider.autoDispose.family<Json, _Period>((ref, p) async {
  return await ref.watch(apiProvider).get('/api/reports/borrowing/summary', query: {'fromDate': p.from, 'toDate': p.to})
      as Json;
});

final topComponentsProvider = FutureProvider.autoDispose.family<List<Json>, _Period>((ref, p) {
  return ref
      .watch(apiProvider)
      .getList('/api/reports/borrowing/top-components', (j) => j, query: {'fromDate': p.from, 'toDate': p.to, 'top': 5});
});

final classUsageProvider = FutureProvider.autoDispose.family<List<Json>, _Period>((ref, p) {
  return ref
      .watch(apiProvider)
      .getList('/api/reports/borrowing/by-class', (j) => j, query: {'fromDate': p.from, 'toDate': p.to});
});


/// Plain names for borrow request statuses, as people say them.
const _statusNames = {
  'Pending': 'Chờ GV duyệt',
  'Approved': 'Chờ lab xác nhận',
  'Ready': 'Sẵn sàng nhận linh kiện',
  'Borrowing': 'Đang mượn',
  'Overdue': 'Quá hạn',
  'Returned': 'Đã trả',
  'Cancelled': 'Đã hủy',
  'Rejected': 'Từ chối',
};

/// Borrowing reports for a period: headline numbers first,
/// then one simple ranked chart per question, each with a sentence saying what it shows.
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  String _period = '30 days';

  /// The range moves every second; freeze it per period so the providers are not re-created on each build.
  final _frozen = <String, ({_Period range, DateTime from, DateTime to})>{};

  ({_Period range, DateTime from, DateTime to}) _rangeOf(String period) {
    return _frozen[period] ??= () {
      final to = DateTime.now();
      final from = to.subtract(Duration(days: _periods[period]!));
      return (range: (from: from.toUtc().toIso8601String(), to: to.toUtc().toIso8601String()), from: from, to: to);
    }();
  }

  @override
  Widget build(BuildContext context) {
    final r = _rangeOf(_period);
    final summary = ref.watch(borrowSummaryProvider(r.range));
    final classes = ref.watch(classUsageProvider(r.range));
    final top = topComponentsProvider(r.range);
    final damages = damagePreviewProvider(r.range);

    final classList = classes.value ?? [];
    int sum(String key) => classList.fold<int>(0, (a, c) => a + (c[key] as int? ?? 0));
    final total = summary.value?['totalRequests'] as int?;
    final broken = sum('damagedUnits') + sum('lostUnits');

    return Scaffold(
      appBar: AppBar(title: const Text('Báo cáo')),
      body: Column(
        children: [
          FilterBar(
            labels: _periods.keys.map((p) => 'Last $p').toList(),
            selected: 'Last $_period',
            onSelected: (v) => setState(() => _period = v.substring(5)),
          ),
          Expanded(
            child: RefreshIndicator.adaptive(
              onRefresh: () async => setState(_frozen.clear),
              child: ListView(
                scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                    child: Text('${formatDate(r.from)} – ${formatDate(r.to)}', style: AppText.footnote()),
                  ),
                  // Headline numbers: what happened in the period at a glance.
                  Row(children: [
                    Expanded(child: _Stat('Đơn mượn', total, CupertinoIcons.doc_text_fill, AppColors.primary)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Stat('Thiết bị giao trong kỳ', classes.hasValue ? sum('issuedQuantity') : null,
                          CupertinoIcons.cube_box_fill, AppColors.indigo),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: _Stat('Linh kiện đang mượn', classes.hasValue ? sum('holdingQuantity') : null,
                          CupertinoIcons.arrow_right_arrow_left, AppColors.warning),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _Stat('Hư hỏng hoặc mất', classes.hasValue ? broken : null,
                          CupertinoIcons.exclamationmark_triangle_fill,
                          broken > 0 ? AppColors.danger : AppColors.success),
                    ),
                  ]),

                  const SectionCaption('Đơn theo trạng thái'),
                  _card(summary, (s) => [
                        ShareDonut(
                          parts: [
                            for (final g in parseList(s['byStatus'], (j) => j))
                              (name: _statusNames[g['key']] ?? '${g['key']}', value: (g['count'] as int).toDouble()),
                          ],
                          format: (v) => '${v.round()} đơn',
                          emptyText: 'Không có đơn mượn trong kỳ.',
                        ),
                      ]),
                  const SectionFooter('Trạng thái hiện tại của các đơn trong kỳ.'),

                  const SectionCaption('Theo lớp'),
                  _card(classes, (list) {
                    if (list.isEmpty) return [_empty('Không lớp nào mượn linh kiện trong kỳ.')];
                    final sorted = [...list]
                      ..sort((a, b) => (b['issuedQuantity'] as int).compareTo(a['issuedQuantity'] as int));
                    return [
                      ClassUsageChart(classes: sorted),
                      for (final c in sorted)
                        GroupedRow(
                          title: c['classCode'] as String,
                          subtitle: [
                            '${c['requestCount']} đơn',
                            '${c['issuedQuantity']} linh kiện đã mượn',
                            '${c['holdingQuantity']} đang giữ',
                          ].join(' · '),
                          trailing: ClassUsageChart.brokenOf(c) > 0
                              ? Text('${ClassUsageChart.brokenOf(c)} hỏng/mất',
                                  style: AppText.subhead(color: AppColors.danger))
                              : null,
                          onTap: () => context.push('/lecturer/classes/${c['classId']}'),
                        ),
                    ];
                  }),
                  const SectionFooter('Biểu đồ vẽ 6 lớp mượn nhiều nhất. Bấm vào lớp để xem chi tiết.'),

                  const SectionCaption('Linh kiện mượn nhiều nhất'),
                  _lazyCard(top, (list) {
                    if (list.isEmpty) return [_empty('Không có gì được mượn trong kỳ.')];
                    final max = list.map((c) => c['totalQuantity'] as int).fold<int>(1, (a, b) => b > a ? b : a);
                    return [
                      for (var i = 0; i < list.length; i++)
                        ReportBar(
                          rank: i + 1,
                          label: list[i]['componentName'] as String,
                          value: list[i]['totalQuantity'] as int,
                          max: max,
                          trailing: '${list[i]['totalQuantity']} ${list[i]['unit']}',
                          caption:
                              'trong ${list[i]['timesBorrowed']} đơn',
                        ),
                    ];
                  }),
                  const SectionFooter('Xếp theo số lượng đã cho sinh viên mượn.'),

                  const SectionCaption('Hư hỏng hoặc mất khi trả'),
                  _lazyCard(damages, (page) {
                    final range = (from: r.range.from, to: r.range.to, label: '${viLabel(_period)} qua');
                    return [
                      if (page.items.isEmpty) _empty('Không có linh kiện hư hỏng hoặc mất trong kỳ.'),
                      for (final d in page.items) DamageRow(d),
                      if (page.totalCount > page.items.length)
                        GroupedRow(
                          title: 'Xem tất cả ${page.totalCount}',
                          titleColor: AppColors.primary,
                          onTap: () => context.push('/reports/damages', extra: range),
                        ),
                    ];
                  }),
                  const SectionFooter('Thiết bị được nhân viên lab đánh dấu hư hỏng hoặc mất khi nhận trả.'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card<T>(AsyncValue<T> value, List<Widget> Function(T data) rows) {
    return value.when(
      skipLoadingOnReload: true,
      loading: () => const Padding(padding: EdgeInsets.all(20), child: CupertinoActivityIndicator()),
      error: (e, _) => GroupedSection(children: [_empty(e.toString())]),
      data: (d) => GroupedSection(children: rows(d)),
    );
  }

  /// A card below the first screen: fetched only when the user scrolls to it.
  Widget _lazyCard<T>(ProviderListenable<AsyncValue<T>> provider, List<Widget> Function(T data) rows) {
    return LazySection<T>(provider: provider, builder: (context, d) => GroupedSection(children: rows(d)));
  }

  Widget _empty(String text) =>
      Padding(padding: const EdgeInsets.all(16), child: Text(text, style: AppText.subhead()));
}

/// Big headline number with its label.
class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.icon, this.color);

  final String label;
  final int? value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsIcon(icon, color, size: 26),
          const SizedBox(height: 10),
          Text(value == null ? '…' : '$value', style: AppText.largeTitle()),
          const SizedBox(height: 2),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.subhead()),
        ],
      ),
    );
  }
}

/// One row of a ranked chart: label and value on top, a single-hue bar underneath (longest = full width).
class ReportBar extends StatelessWidget {
  const ReportBar({super.key, required this.label, required this.value, required this.max, required this.trailing, this.rank, this.caption});

  final String label;
  final int value;
  final int max;
  final String trailing;
  final int? rank;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final fraction = max <= 0 ? 0.0 : (value / max).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (rank != null) ...[
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: Color(0xFFEFEFF4), shape: BoxShape.circle),
              child: Text('$rank', style: AppText.footnote(color: AppColors.label, weight: FontWeight.w600)),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body())),
                  const SizedBox(width: 8),
                  Text(trailing, style: AppText.headline()),
                ]),
                if (caption != null) Text(caption!, style: AppText.footnote()),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, box) => Stack(children: [
                    Container(
                      height: 8,
                      decoration:
                          BoxDecoration(color: const Color(0xFFEFEFF4), borderRadius: BorderRadius.circular(4)),
                    ),
                    Container(
                      height: 8,
                      width: box.maxWidth * fraction,
                      decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(4)),
                    ),
                  ]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<Paged<Json>> loadDamages(ApiClient api, ReportRange r, int page, {int size = kPageSize}) =>
    api.getPaged('/api/reports/borrowing/damages', (j) => j, query: _rangeQuery(r), page: page, size: size);

final damagesProvider = FutureProvider.autoDispose.family<Paged<Json>, ReportRange>((ref, r) {
  return loadDamages(ref.watch(apiProvider), r, 1);
});

/// One unit that came back damaged or lost.
class DamageRow extends StatelessWidget {
  const DamageRow(this.d, {super.key});

  final Json d;

  @override
  Widget build(BuildContext context) {
    final lost = d['returnCondition'] == 'Lost';
    return GroupedRow(
      leading: SettingsIcon(
        lost ? CupertinoIcons.question_circle_fill : CupertinoIcons.exclamationmark_triangle_fill,
        lost ? AppColors.danger : AppColors.warning,
      ),
      title: '${d['componentName']}${d['itemCode'] == null ? '' : ' · ${d['itemCode']}'}',
      subtitle: [
        d['requesterName'] as String,
        ?d['classCode'] as String?,
        '#${d['requestCode']}',
        formatDate(parseDate(d['returnedAt'])),
      ].join(' · '),
      trailing: StatusBadge(lost ? 'Lost' : 'Damaged'),
      onTap: () => context.push('/borrow/${d['borrowRequestId']}'),
    );
  }
}

/// Every unit returned damaged or lost in the period, newest first.
class DamageReportScreen extends ConsumerWidget {
  const DamageReportScreen({super.key, required this.range});

  final ReportRange range;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Hư hỏng và mất')),
      body: AsyncBody<Paged<Json>>(
        value: ref.watch(damagesProvider(range)),
        onRefresh: () async => ref.invalidate(damagesProvider(range)),
        builder: (page) => page.items.isEmpty
            ? _emptyList('Không có linh kiện hư hỏng hoặc mất trong ${range.label}.', CupertinoIcons.checkmark_seal)
            : PagedList<Json>(
                firstPage: page,
                loadPage: (p) => loadDamages(ref.read(apiProvider), range, p),
                header: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text('${page.totalCount} thiết bị · ${range.label}', style: AppText.footnote()),
                  ),
                ],
                build: (items) => [
                  GroupedSection(dividerIndent: 58, children: [for (final d in items) DamageRow(d)]),
                  const SectionFooter('Ghi nhận khi nhân viên lab kiểm tra đồ trả. Bấm để mở đơn mượn.'),
                ],
              ),
      ),
    );
  }
}

final damagePreviewProvider = FutureProvider.autoDispose.family<Paged<Json>, ({String from, String to})>((ref, p) {
  return loadDamages(ref.watch(apiProvider), (from: p.from, to: p.to, label: ''), 1, size: 5);
});
