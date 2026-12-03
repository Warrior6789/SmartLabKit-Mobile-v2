import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/charts.dart';

/// Per class: items lent (blue) next to items damaged or lost (red).
/// [classes] are `ClassUsageResponse` rows; the 6 classes that borrowed most are drawn.
class ClassUsageChart extends StatelessWidget {
  const ClassUsageChart({super.key, required this.classes});

  final List<Json> classes;

  static const _maxClasses = 6;
  static const _gridLines = 4;

  static int brokenOf(Json c) => (c['damagedUnits'] as int? ?? 0) + (c['lostUnits'] as int? ?? 0);

  @override
  Widget build(BuildContext context) {
    final rows = [...classes]..sort((a, b) => (b['issuedQuantity'] as int).compareTo(a['issuedQuantity'] as int));
    final shown = rows.take(_maxClasses).toList();

    var highest = 0;
    for (final c in shown) {
      highest = math.max(highest, math.max(c['issuedQuantity'] as int, brokenOf(c)));
    }
    final step = niceStep(math.max(highest / _gridLines, 1));
    final maxY = step * _gridLines;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 16, 12),
      child: Column(
        children: [
          SizedBox(
            height: 190,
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
                  getTooltipItem: (group, _, rod, rodIndex) {
                    final c = shown[group.x];
                    String text;
                    if (rodIndex == 0) {
                      text = '${c['classCode']}\n${c['issuedQuantity']} linh kiện đã mượn';
                    } else {
                      text = '${c['classCode']}\n${c['damagedUnits']} hỏng · ${c['lostUnits']} mất';
                    }
                    return BarTooltipItem(text, const TextStyle(color: Colors.white, fontSize: 12));
                  },
                ),
              ),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: step,
                    reservedSize: 32,
                    getTitlesWidget: (value, meta) => Text('${value.round()}', style: AppText.footnote()),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 28,
                    getTitlesWidget: (value, meta) => Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${shown[value.toInt()]['classCode']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.footnote(),
                      ),
                    ),
                  ),
                ),
              ),
              barGroups: [
                for (var i = 0; i < shown.length; i++)
                  BarChartGroupData(x: i, barsSpace: 4, barRods: [
                    BarChartRodData(
                      toY: (shown[i]['issuedQuantity'] as int).toDouble(),
                      color: AppColors.primary,
                      width: 12,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                    ),
                    BarChartRodData(
                      toY: brokenOf(shown[i]).toDouble(),
                      color: AppColors.danger,
                      width: 12,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                    ),
                  ]),
              ],
            )),
          ),
          const SizedBox(height: 12),
          const Wrap(spacing: 16, children: [
            LegendDot('Đã mượn', AppColors.primary),
            LegendDot('Hư hỏng hoặc mất', AppColors.danger),
          ]),
        ],
      ),
    );
  }
}
