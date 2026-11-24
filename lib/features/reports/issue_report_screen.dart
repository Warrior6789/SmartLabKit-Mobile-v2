import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/charts.dart';
import '../../core/widgets/common.dart';
import 'reports_screens.dart';

/// Issue reports created in the period (`GET /api/reports/issues`): Admin and inventory managers see every lab,
/// Lab Staff only the labs they run. Lecturers are refused by the API, so they get no entry point.
final issueSummaryProvider = FutureProvider.autoDispose.family<Json, ({String from, String to})>((ref, p) async {
  return await ref.watch(apiProvider).get('/api/reports/issues', query: {'fromDate': p.from, 'toDate': p.to}) as Json;
});

const _periods = {'30 days': 30, '90 days': 90, '1 year': 365};

/// Issue summary: total, damaged, burnt, lost and the components reported most.
class IssueReportScreen extends ConsumerStatefulWidget {
  const IssueReportScreen({super.key});

  @override
  ConsumerState<IssueReportScreen> createState() => _IssueReportScreenState();
}

class _IssueReportScreenState extends ConsumerState<IssueReportScreen> {
  String _period = '30 days';

  /// The range moves every second; freeze it per period so the provider is not re-created on each build.
  final _frozen = <String, ({String from, String to})>{};

  ({String from, String to}) _rangeOf(String period) => _frozen[period] ??= () {
        final to = DateTime.now();
        final from = to.subtract(Duration(days: _periods[period]!));
        return (from: from.toUtc().toIso8601String(), to: to.toUtc().toIso8601String());
      }();

  @override
  Widget build(BuildContext context) {
    final range = _rangeOf(_period);
    final value = ref.watch(issueSummaryProvider(range));
    return Scaffold(
      appBar: AppBar(title: const Text('Báo cáo sự cố')),
      body: Column(
        children: [
          FilterBar(
            labels: _periods.keys.map((p) => 'Last $p').toList(),
            selected: 'Last $_period',
            onSelected: (v) => setState(() => _period = v.substring(5)),
          ),
          Expanded(
            child: AsyncBody<Json>(
              value: value,
              onRefresh: () async {
                setState(_frozen.clear);
              },
              builder: (s) => _body(s),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(Json s) {
    final total = s['totalIssues'] as int? ?? 0;
    final byType = parseList(s['byType'], (j) => j);
    final top = parseList(s['topComponents'], (j) => j);
    int countOf(String type) => byType.where((g) => g['key'] == type).fold<int>(0, (sum, g) => sum + (g['count'] as int));
    final from = DateTime.tryParse('${s['fromDate']}');
    final to = DateTime.tryParse('${s['toDate']}');

    List<({String name, double value})> parts(List<Json> groups) => [
          for (final g in groups) (name: viLabel('${g['key']}'), value: (g['count'] as int).toDouble()),
        ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        if (from != null && to != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: Text('${formatDate(from)} – ${formatDate(to)}', style: AppText.footnote()),
          ),
        Row(children: [
          Expanded(child: _Tile('Tổng sự cố', '$total', CupertinoIcons.exclamationmark_triangle_fill, AppColors.warning)),
          const SizedBox(width: 12),
          Expanded(child: _typeTile('Hư hỏng', countOf('Damaged'), CupertinoIcons.wrench_fill)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _typeTile('Cháy', countOf('Burnt'), CupertinoIcons.flame_fill)),
          const SizedBox(width: 12),
          Expanded(child: _typeTile('Mất', countOf('Lost'), CupertinoIcons.question_circle_fill)),
        ]),
        const SectionFooter('Không tính sự cố bị từ chối hoặc hủy.'),

        const SectionCaption('Theo loại'),
        GroupedSection(children: [
          ShareDonut(parts: parts(byType), format: (v) => '${v.round()} sự cố', emptyText: 'Không có sự cố trong kỳ.'),
        ]),

        const SectionCaption('Linh kiện nhiều sự cố nhất'),
        GroupedSection(children: [
          if (top.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Không có sự cố trong kỳ.', style: AppText.subhead()),
            ),
          for (var i = 0; i < top.length; i++)
            ReportBar(
              rank: i + 1,
              label: '${top[i]['name'] ?? top[i]['key']}',
              caption: top[i]['name'] == null ? null : '${top[i]['key']}',
              value: top[i]['count'] as int,
              max: top.first['count'] as int,
              trailing: '${top[i]['count']} sự cố',
            ),
        ]),
        const SectionFooter('Tối đa 10 linh kiện.'),
      ],
    );
  }
}

_Tile _typeTile(String label, int count, IconData icon) =>
    _Tile(label, '$count', icon, count > 0 ? AppColors.danger : AppColors.success);

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value, this.icon, this.color);

  final String label;
  final String value;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: _content(),
    );
  }

  Widget _content() {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsIcon(icon, color, size: 28),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, maxLines: 1, style: AppText.largeTitle()),
          ),
          const SizedBox(height: 2),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.subhead()),
        ],
      ),
    );
  }
}
