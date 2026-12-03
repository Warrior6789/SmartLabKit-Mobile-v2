import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../reports/reports_screens.dart';
import 'report_charts.dart';

final _money = NumberFormat.decimalPattern('vi');

/// Vietnamese đồng, no decimals: 1.250.000 ₫.
String formatMoney(num? value) => value == null ? '—' : '${_money.format(value.round())} ₫';

Widget _empty(String text) => Padding(padding: const EdgeInsets.all(16), child: Text(text, style: AppText.subhead()));

Widget _emptyList(String text, IconData icon) => ListView(children: [const SizedBox(height: 60), EmptyView(text, icon: icon)]);

// ───────────────────────────── Warranty expiring ─────────────────────────────

Future<Paged<Json>> loadWarranty(ApiClient api, int days, int page, {int size = kPageSize}) =>
    api.getPaged('/api/reports/inventory/warranty-expiring', (j) => j, query: {'days': days}, page: page, size: size);

const _warrantyWindows = {'30 days': 30, '90 days': 90, '1 year': 365};

final warrantyProvider = FutureProvider.autoDispose.family<Paged<Json>, int>((ref, days) {
  return loadWarranty(ref.watch(apiProvider), days, 1);
});

/// A high-value unit whose warranty ends soon.
class WarrantyRow extends StatelessWidget {
  const WarrantyRow(this.w, {super.key});

  final Json w;

  @override
  Widget build(BuildContext context) {
    final days = w['daysLeft'] as int;
    final color = days <= 7 ? AppColors.danger : (days <= 30 ? AppColors.warning : AppColors.neutral);
    return GroupedRow(
      leading: SettingsIcon(CupertinoIcons.shield_lefthalf_fill, color),
      title: '${w['componentName']} · ${w['itemCode']}',
      subtitle: [
        if (w['serialNumber'] != null) 'S/N ${w['serialNumber']}',
        locationLabel(w['roomCode'] as String?, w['cabinetCode'] as String?),
        'hết hạn ${formatDate(parseDate(w['warrantyExpiresAt']))}',
      ].join(' · '),
      trailing: Text(days <= 0 ? 'today' : '$days ngày', style: AppText.headline(color: color)),
      onTap: () => context.push('/staff/units/${w['itemId']}'),
    );
  }
}

class WarrantyReportScreen extends ConsumerStatefulWidget {
  const WarrantyReportScreen({super.key});

  @override
  ConsumerState<WarrantyReportScreen> createState() => _WarrantyReportScreenState();
}

class _WarrantyReportScreenState extends ConsumerState<WarrantyReportScreen> {
  String _window = '30 days';

  @override
  Widget build(BuildContext context) {
    final days = _warrantyWindows[_window]!;
    return Scaffold(
      appBar: AppBar(title: const Text('Sắp hết bảo hành')),
      body: Column(
        children: [
          FilterBar(
            labels: _warrantyWindows.keys.map((w) => 'Next $w').toList(),
            selected: 'Next $_window',
            onSelected: (v) => setState(() => _window = v.substring(5)),
          ),
          Expanded(
            child: AsyncBody<Paged<Json>>(
              value: ref.watch(warrantyProvider(days)),
              onRefresh: () async => ref.invalidate(warrantyProvider(days)),
              builder: (page) => page.items.isEmpty
                  ? _emptyList('Không có bảo hành hết hạn trong ${viLabel(_window)} tới.', CupertinoIcons.shield_fill)
                  : PagedList<Json>(
                      firstPage: page,
                      loadPage: (p) => loadWarranty(ref.read(apiProvider), days, p),
                      header: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                          child: Text('${page.totalCount} thiết bị, gần hết hạn nhất lên đầu', style: AppText.footnote()),
                        ),
                      ],
                      build: (items) => [
                        GroupedSection(dividerIndent: 58, children: [for (final w in items) WarrantyRow(w)]),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Stock summary ─────────────────────────────

Future<Paged<Json>> _loadStock(ApiClient api, ({String search, bool lowOnly}) q, int page) => api.getPaged(
      q.lowOnly ? '/api/reports/inventory/low-stock' : '/api/reports/inventory/stock-summary',
      (j) => j,
      query: {'search': q.search},
      page: page,
      size: kPageSize,
    );

final stockSummaryProvider = FutureProvider.autoDispose.family<Paged<Json>, ({String search, bool lowOnly})>((ref, q) {
  return _loadStock(ref.watch(apiProvider), q, 1);
});

/// Stock per component: available, on loan, lost or retired. Tap one for its stock card.
class StockSummaryScreen extends ConsumerStatefulWidget {
  const StockSummaryScreen({super.key, this.lowOnly = false});

  /// Opens on the components below their minimum stock.
  final bool lowOnly;

  @override
  ConsumerState<StockSummaryScreen> createState() => _StockSummaryScreenState();
}

class _StockSummaryScreenState extends ConsumerState<StockSummaryScreen> {
  String _search = '';
  late String _filter = widget.lowOnly ? 'Low stock' : 'All';
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = (search: _search, lowOnly: _filter == 'Low stock');
    return Scaffold(
      appBar: AppBar(title: const Text('Tổng hợp tồn kho')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: CupertinoSearchTextField(
              controller: _searchController,
              placeholder: 'Tìm theo mã hoặc tên',
              style: AppText.body(),
              onSubmitted: (v) => setState(() => _search = v.trim()),
              onSuffixTap: () {
                _searchController.clear();
                setState(() => _search = '');
              },
            ),
          ),
          FilterBar(
            labels: const ['All', 'Low stock'],
            selected: _filter,
            onSelected: (f) => setState(() => _filter = f),
          ),
          Expanded(
            child: AsyncBody<Paged<Json>>(
              value: ref.watch(stockSummaryProvider(q)),
              onRefresh: () async => ref.invalidate(stockSummaryProvider(q)),
              builder: (page) => page.items.isEmpty
                  ? _emptyList(q.lowOnly ? 'Mọi linh kiện đều trên mức tồn tối thiểu.' : 'Không tìm thấy linh kiện.',
                      CupertinoIcons.cube_box)
                  : PagedList<Json>(
                      firstPage: page,
                      loadPage: (p) => _loadStock(ref.read(apiProvider), q, p),
                      header: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                          child: Text('${page.totalCount} linh kiện', style: AppText.footnote()),
                        ),
                      ],
                      build: (items) => [
                        GroupedSection(
                          dividerIndent: 58,
                          children: [for (final s in items) _stockRow(context, s, q.lowOnly)],
                        ),
                        const SectionFooter('Bấm vào linh kiện để xem nhập xuất theo kỳ.'),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stockRow(BuildContext context, Json s, bool lowOnly) {
    final low = lowOnly || s['isLowStock'] == true;
    final unit = s['unit'] as String;
    return GroupedRow(
      leading: SettingsIcon(CupertinoIcons.cube_box_fill, low ? AppColors.danger : AppColors.primary),
      title: s['componentName'] as String,
      subtitle: lowOnly
          ? '${s['componentCode']} · ${s['available']} $unit còn lại · tối thiểu ${s['minStock']}'
          : [
              '${s['componentCode']}',
              '${s['borrowed']} đang mượn',
              if ((s['lostOrRetired'] as int? ?? 0) > 0) '${s['lostOrRetired']} mất/loại bỏ',
            ].join(' · '),
      trailing: lowOnly
          ? null
          : Text('${s['available']} $unit', style: AppText.headline(color: low ? AppColors.danger : AppColors.label)),
      onTap: () => context.push('/reports/stock/${s['componentId']}', extra: s['componentName']),
    );
  }
}

// ───────────────────────────── Stock card (movements) ─────────────────────────────

const _movementPeriods = {'30 days': 30, '90 days': 90, '1 year': 365};

final stockMovementsProvider =
    FutureProvider.autoDispose.family<Json, ({String componentId, String from, String to})>((ref, q) async {
  return await ref.watch(apiProvider).get('/api/reports/inventory/movements',
      query: {'componentId': q.componentId, 'fromDate': q.from, 'toDate': q.to}) as Json;
});

/// Readable names for inventory transaction types.
String transactionName(String type) => switch (type) {
      'Receipt' => 'Nhập kho',
      'ReceiptCancel' => 'Hủy phiếu nhập',
      'Adjust' => 'Điều chỉnh',
      'Move' => 'Chuyển với lab khác',
      'Retire' => 'Mất, loại bỏ, tìm lại được',
      'Borrow' => 'Cho mượn',
      'Return' => 'Trả về',
      _ => type,
    };

/// Opening balance, what came in and went out by transaction type, closing balance.
class StockMovementScreen extends ConsumerStatefulWidget {
  const StockMovementScreen({super.key, required this.componentId, this.name});

  final String componentId;
  final String? name;

  @override
  ConsumerState<StockMovementScreen> createState() => _StockMovementScreenState();
}

class _StockMovementScreenState extends ConsumerState<StockMovementScreen> {
  String _period = '30 days';
  final _frozen = <String, ({String componentId, String from, String to})>{};

  ({String componentId, String from, String to}) _query() => _frozen[_period] ??= () {
        final to = DateTime.now();
        final from = to.subtract(Duration(days: _movementPeriods[_period]!));
        return (
          componentId: widget.componentId,
          from: from.toUtc().toIso8601String(),
          to: to.toUtc().toIso8601String(),
        );
      }();

  @override
  Widget build(BuildContext context) {
    final q = _query();
    return Scaffold(
      appBar: AppBar(title: Text(widget.name ?? 'Thẻ kho')),
      body: Column(
        children: [
          FilterBar(
            labels: _movementPeriods.keys.map((p) => 'Last $p').toList(),
            selected: 'Last $_period',
            onSelected: (v) => setState(() => _period = v.substring(5)),
          ),
          Expanded(
            child: AsyncBody<Json>(
              value: ref.watch(stockMovementsProvider(q)),
              onRefresh: () async => setState(_frozen.clear),
              builder: (m) {
                final unit = m['unit'] as String;
                final types = parseList(m['types'], (j) => j);
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                      child: Text(
                        '${m['componentCode']} · ${formatDate(parseDate(m['fromDate']))} – '
                        '${formatDate(parseDate(m['toDate']))}',
                        style: AppText.footnote(),
                      ),
                    ),
                    GroupedSection(children: [
                      ValueRow('Tồn đầu kỳ', '${m['openingBalance']} $unit'),
                      ValueRow('Nhập', '+${m['totalIn']} $unit'),
                      ValueRow('Xuất', '−${m['totalOut']} $unit'),
                      ValueRow('Tồn cuối kỳ', '${m['closingBalance']} $unit'),
                    ]),
                    const SectionCaption('Theo loại giao dịch'),
                    GroupedSection(children: [
                      if (types.isEmpty) _empty('Không có nhập xuất trong kỳ.'),
                      for (final t in types)
                        GroupedRow(
                          title: transactionName(t['type'] as String),
                          trailing: Text(
                            [
                              if ((t['quantityIn'] as int) > 0) '+${t['quantityIn']}',
                              if ((t['quantityOut'] as int) > 0) '−${t['quantityOut']}',
                            ].join('  '),
                            style: AppText.headline(),
                          ),
                        ),
                    ]),
                    GroupedSection(children: [
                      GroupedRow(
                        leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
                        title: 'Mở linh kiện',
                        onTap: () => context.push('/components/${widget.componentId}'),
                      ),
                    ]),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────────── Inventory report data ─────────────────────────────

final stockValueProvider = FutureProvider.autoDispose<Json>((ref) async {
  return await ref.watch(apiProvider).get('/api/reports/inventory/stock-value') as Json;
});

final receiptReportProvider = FutureProvider.autoDispose.family<Json, ({String from, String to})>((ref, p) async {
  return await ref
      .watch(apiProvider)
      .get('/api/reports/inventory/receipts', query: {'fromDate': p.from, 'toDate': p.to, 'groupBy': 'month'}) as Json;
});

final lossReportProvider = FutureProvider.autoDispose.family<Json, ({String from, String to})>((ref, p) async {
  return await ref.watch(apiProvider).get('/api/reports/inventory/losses', query: {'fromDate': p.from, 'toDate': p.to})
      as Json;
});

final warrantyPreviewProvider = FutureProvider.autoDispose<Paged<Json>>((ref) {
  return loadWarranty(ref.watch(apiProvider), 30, 1, size: 5);
});

// ───────────────────────────── Inventory reports ─────────────────────────────

const _reportPeriods = {'30 days': 30, '90 days': 90, '1 year': 365};

typedef _Period = ({String from, String to});

/// Stock value now, receipts and losses in the period, warranties ending soon and a link to stock per component.
class InventoryReportsScreen extends ConsumerStatefulWidget {
  const InventoryReportsScreen({super.key});

  @override
  ConsumerState<InventoryReportsScreen> createState() => _InventoryReportsScreenState();
}

class _InventoryReportsScreenState extends ConsumerState<InventoryReportsScreen> {
  String _period = '30 days';

  /// The range moves every second; freeze it per period so the providers are not re-created on each build.
  final _frozen = <String, _Period>{};

  _Period _rangeOf(String period) => _frozen[period] ??= () {
        final to = DateTime.now();
        final from = to.subtract(Duration(days: _reportPeriods[period]!));
        return (from: from.toUtc().toIso8601String(), to: to.toUtc().toIso8601String());
      }();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Báo cáo kho')),
      body: Column(
        children: [
          FilterBar(
            labels: _reportPeriods.keys.map((p) => 'Last $p').toList(),
            selected: 'Last $_period',
            onSelected: (v) => setState(() => _period = v.substring(5)),
          ),
          Expanded(
            child: RefreshIndicator.adaptive(
              onRefresh: () async {
                setState(_frozen.clear);
                ref.invalidate(stockValueProvider);
                ref.invalidate(warrantyPreviewProvider);
              },
              child: ListView(
                scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                children: _inventory(context, _rangeOf(_period)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Each card is a [LazySection], and the list builds a card only when it scrolls into view,
  /// so a report is fetched only when the user reaches it.
  List<Widget> _inventory(BuildContext context, _Period p) {
    final value = stockValueProvider;
    final receipts = receiptReportProvider(p);
    final losses = lossReportProvider(p);
    final warranty = warrantyPreviewProvider;

    List<Widget> moneyBars(List<Json> groups, {int top = 5}) {
      final rows = [...groups]..sort((a, b) => (b['value'] as num).compareTo(a['value'] as num));
      final shown = rows.take(top).toList();
      if (shown.isEmpty) return [];
      final max = (shown.first['value'] as num).round();
      return [
        for (final g in shown)
          ReportBar(
            label: '${g['key']}',
            value: (g['value'] as num).round(),
            max: max,
            trailing: formatMoney(g['value'] as num),
          ),
      ];
    }

    return [
      const SectionCaption('Giá trị kho hiện tại'),
      _card(value, (v) => [
            ValueRow('Tổng', formatMoney(v['totalValue'] as num?)),
            ValueRow('Thiết bị', formatMoney(v['unitValue'] as num?)),
            ValueRow('Vật tư tiêu hao', formatMoney(v['consumableValue'] as num?)),
            CategoryValuePie(groups: parseList(v['byCategory'], (j) => j)),
          ]),
      const SectionFooter('Thiết bị theo giá mua, vật tư theo giá nhập gần nhất. Tỉ lệ giá trị theo danh mục.'),

      _card(value, (v) {
        final rooms = moneyBars(parseList(v['byRoom'], (j) => j), top: 10);
        return rooms.isEmpty ? [_empty('Không lab nào có hàng.')] : rooms;
      }),
      const SectionFooter('Giá trị tại từng lab.'),

      const SectionCaption('Hàng đã nhập'),
      _card(receipts, (s) {
        return [
          ValueRow('Phiếu hoàn tất', '${s['receiptCount']}'),
          ValueRow('Tổng tiền', formatMoney(s['totalAmount'] as num?)),
        ];
      }),
      const SectionFooter('Các phiếu nhập hoàn tất trong kỳ.'),
      const SizedBox(height: 12),
      _card(receipts, (s) => [
            MonthlyReceiptChart(
              groups: parseList(s['groups'], (j) => j),
              from: DateTime.parse(p.from).toLocal(),
              to: DateTime.parse(p.to).toLocal(),
            ),
          ]),
      const SectionFooter('Tiền nhập theo tháng. Chạm vào cột để xem chi tiết.'),

      const SectionCaption('Thất thoát'),
      _card(losses, (s) {
        final items = parseList(s['items'], (j) => j)
          ..sort((a, b) => (b['value'] as num).compareTo(a['value'] as num));
        return [
          ValueRow('Thiết bị mất', '${s['lostUnits']}'),
          ValueRow('Thiết bị loại bỏ', '${s['retiredUnits']}'),
          ValueRow('Vật tư giảm do điều chỉnh', '${s['adjustedOutQuantity']}'),
          ValueRow('Giá trị', formatMoney(s['totalValue'] as num?)),
          for (final i in items.take(5))
            GroupedRow(
              title: i['componentName'] as String,
              subtitle: [
                '${i['componentCode']}',
                if ((i['lostUnits'] as int) > 0) '${i['lostUnits']} mất',
                if ((i['retiredUnits'] as int) > 0) '${i['retiredUnits']} loại bỏ',
                if ((i['adjustedOutQuantity'] as int) > 0) '−${i['adjustedOutQuantity']} điều chỉnh',
              ].join(' · '),
              trailing: Text(formatMoney(i['value'] as num), style: AppText.headline()),
              onTap: () => context.push('/reports/stock/${i['componentId']}', extra: i['componentName']),
            ),
        ];
      }),
      const SectionFooter('Thiết bị mất, loại bỏ và vật tư giảm do điều chỉnh trong kỳ.'),

      const SectionCaption('Bảo hành hết trong 30 ngày'),
      _card(warranty, (page) => [
            if (page.items.isEmpty) _empty('Không có bảo hành hết hạn trong 30 ngày tới.'),
            for (final w in page.items) WarrantyRow(w),
            GroupedRow(
              title: page.totalCount > page.items.length ? 'Xem tất cả ${page.totalCount}' : 'Xem xa hơn',
              titleColor: AppColors.primary,
              onTap: () => context.push('/reports/warranty'),
            ),
          ]),

      const SectionCaption('Tồn kho'),
      GroupedSection(
        dividerIndent: 58,
        children: [
          GroupedRow(
            leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
            title: 'Tồn theo linh kiện',
            subtitle: 'Còn, đang mượn, mất · thẻ kho',
            onTap: () => context.push('/reports/stock'),
          ),
        ],
      ),
    ];
  }

  Widget _card<T>(ProviderListenable<AsyncValue<T>> provider, List<Widget> Function(T data) rows) {
    return LazySection<T>(provider: provider, builder: (context, d) => GroupedSection(children: rows(d)));
  }
}
