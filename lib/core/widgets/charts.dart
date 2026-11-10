import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../theme.dart';

/// Slice and series colors, in order.
const chartColors = [
  AppColors.primary,
  AppColors.success,
  AppColors.warning,
  AppColors.indigo,
  AppColors.teal,
  AppColors.neutral,
];

/// Rounds [raw] up to 1, 2, 2.5, 3, 4 or 5 times a power of ten, so grid lines land on round numbers.
/// [minimum] is used when there is no data, so an empty chart still has an axis.
double niceStep(double raw, {double minimum = 1}) {
  if (raw <= 0) return minimum;
  var magnitude = 1.0;
  while (magnitude * 10 <= raw) {
    magnitude *= 10;
  }
  while (magnitude > raw) {
    magnitude /= 10;
  }
  for (final factor in [1.0, 2.0, 2.5, 3.0, 4.0, 5.0, 10.0]) {
    if (magnitude * factor >= raw) return magnitude * factor;
  }
  return magnitude * 10;
}

/// Colored dot with a label, for chart legends.
class LegendDot extends StatelessWidget {
  const LegendDot(this.label, this.color, {super.key});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 6),
      Text(label, style: AppText.footnote()),
    ]);
  }
}

/// Donut chart of how a total splits into parts, with a legend underneath.
/// The 5 biggest parts get their own slice, the rest are summed into "Khác".
class ShareDonut extends StatelessWidget {
  const ShareDonut({super.key, required this.parts, required this.format, required this.emptyText});

  final List<({String name, double value})> parts;

  /// Text for a part's value in the legend, e.g. money or "12 đơn".
  final String Function(double value) format;

  /// Shown instead of the chart when every part is 0.
  final String emptyText;

  @override
  Widget build(BuildContext context) {
    final sorted = [...parts]..sort((a, b) => b.value.compareTo(a.value));
    final slices = sorted.take(5).toList();
    final rest = sorted.skip(5).fold<double>(0, (sum, p) => sum + p.value);
    if (rest > 0) slices.add((name: 'Khác', value: rest));

    final total = slices.fold<double>(0, (sum, s) => sum + s.value);
    if (total <= 0) {
      return Padding(padding: const EdgeInsets.all(16), child: Text(emptyText, style: AppText.subhead()));
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          SizedBox(
            height: 180,
            child: PieChart(PieChartData(
              centerSpaceRadius: 50,
              sectionsSpace: 2,
              sections: [
                for (var i = 0; i < slices.length; i++)
                  PieChartSectionData(
                    value: slices[i].value,
                    color: chartColors[i],
                    radius: 34,
                    title: '${(slices[i].value / total * 100).round()}%',
                    titleStyle: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                    showTitle: slices[i].value / total >= 0.06,
                  ),
              ],
            )),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < slices.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(color: chartColors[i], shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(slices[i].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.subhead()),
                ),
                Text(format(slices[i].value), style: AppText.subhead(color: AppColors.label)),
              ]),
            ),
        ],
      ),
    );
  }
}
