import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/charts.dart';
import 'stock_report_screens.dart';

/// Column chart of receipt amount per month over the whole period [from]..[to]:
/// every month gets a column, months without receipts show 0.
/// [groups] are `{ key: "yyyy-MM", receiptCount, amount }`.
class MonthlyReceiptChart extends StatelessWidget {
  const MonthlyReceiptChart({super.key, required this.groups, required this.from, required this.to});

  final List<Json> groups;
  final DateTime from;
  final DateTime to;

  static const _gridLines = 4;

  @override
  Widget build(BuildContext context) {
    final byKey = {for (final g in groups) '${g['key']}': g};
    final months = <DateTime>[];
    for (var m = DateTime(from.year, from.month); !m.isAfter(DateTime(to.year, to.month)); m = DateTime(m.year, m.month + 1)) {
      months.add(m);
    }

    final amounts = <double>[];
    final counts = <int>[];
    for (final m in months) {
      final g = byKey[_key(m)];
      if (g == null) {
        amounts.add(0);
        counts.add(0);
      } else {
        amounts.add((g['amount'] as num).toDouble());
        counts.add(g['receiptCount'] as int);
      }
    }

    final highest = amounts.fold<double>(0, (a, b) => b > a ? b : a);
    final step = niceStep(highest / _gridLines, minimum: 1000000);
    final maxY = step * _gridLines;
    final barWidth = months.length > 8 ? 12.0 : 24.0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 16, 8),
      child: SizedBox(
        height: 180,
        child: BarChart(BarChartData(
          minY: 0,
          maxY: maxY,
          alignment: BarChartAlignment.spaceAround,
          borderData: FlBorderData(show: false),
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: step,
            getDrawingHorizontalLine: (_) => const FlLine(color: AppColors.border, strokeWidth: 0.5),
          ),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipColor: (_) => AppColors.label,
              getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                '${formatMoney(rod.toY)}\n${counts[group.x]} phiếu',
                const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          ),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                interval: step,
                reservedSize: 40,
                getTitlesWidget: (value, meta) => Text(_axisLabel(value), style: AppText.footnote()),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                getTitlesWidget: (value, meta) => Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('T${months[value.toInt()].month}', style: AppText.footnote()),
                ),
              ),
            ),
          ),
          barGroups: [
            for (var i = 0; i < months.length; i++)
              BarChartGroupData(x: i, barRods: [
                BarChartRodData(
                  toY: amounts[i],
                  color: AppColors.primary,
                  width: barWidth,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                ),
              ]),
          ],
        )),
      ),
    );
  }

  static String _key(DateTime m) => '${m.year}-${m.month.toString().padLeft(2, '0')}';

  /// Short axis label without currency: 0, 500k, 5tr, 2,5tr, 1tỷ.
  static String _axisLabel(double value) {
    if (value == 0) return '0';
    if (value >= 1e9) return '${_trim(value / 1e9)}tỷ';
    if (value >= 1e6) return '${_trim(value / 1e6)}tr';
    return '${_trim(value / 1e3)}k';
  }

  static String _trim(double v) {
    if (v == v.roundToDouble()) return v.round().toString();
    return v.toStringAsFixed(1).replaceAll('.', ',');
  }
}

/// Donut chart of stock value per category; [groups] are `{ key, value }`.
class CategoryValuePie extends StatelessWidget {
  const CategoryValuePie({super.key, required this.groups});

  final List<Json> groups;

  @override
  Widget build(BuildContext context) {
    return ShareDonut(
      parts: [for (final g in groups) (name: '${g['key']}', value: (g['value'] as num).toDouble())],
      format: formatMoney,
      emptyText: 'Kho chưa có giá trị.',
    );
  }
}
