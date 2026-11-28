import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';
import 'audit_screens.dart';
import 'inventory_widgets.dart';
import 'receipt_screens.dart';
import 'stock_report_screens.dart';

final inventoryDashboardProvider = FutureProvider.autoDispose<Json>((ref) async {
  return await ref.watch(apiProvider).get('/api/reports/dashboard') as Json;
});

final lowStockPreviewProvider = FutureProvider.autoDispose<Paged<Json>>((ref) {
  return ref.watch(apiProvider).getPaged('/api/reports/inventory/low-stock', (j) => j, size: 5);
});

/// Inventory Home: what the stock looks like now and what needs attention.
class InventoryHomeScreen extends ConsumerWidget {
  const InventoryHomeScreen({super.key, required this.onOpenTab});

  /// Switches the bottom tab: 1 = Components, 2 = Receipts, 3 = Audits.
  final ValueChanged<int> onOpenTab;

  void _refresh(WidgetRef ref) {
    ref.invalidate(inventoryDashboardProvider);
    ref.invalidate(lowStockPreviewProvider);
    ref.invalidate(warrantyPreviewProvider);
    ref.invalidate(openAuditCountProvider);
    ref.invalidate(receiptsProvider);
    ref.invalidate(unreadCountProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final d = ref.watch(inventoryDashboardProvider).value;
    final warranty = ref.watch(warrantyPreviewProvider).value;

    // '…' while loading, '—' when the server hides a figure from this role.
    String count(String key) => d == null ? '…' : (d[key] == null ? '—' : '${d[key]}');
    String money(String key) => d == null ? '…' : (d[key] == null ? '—' : formatMoney(d[key] as num));
    final low = d?['lowStockCount'] as int? ?? 0;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator.adaptive(
          onRefresh: () async => _refresh(ref),
          child: ListView(
            scrollCacheExtent: const ScrollCacheExtent.pixels(0),
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 32),
            children: [
              Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(formatDate(DateTime.now()), style: AppText.footnote()),
                    Text('Xin chào, ${user.fullName}', style: AppText.largeTitle()),
                  ]),
                ),
                const NotificationBell(),
              ]),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionCaption('Tồn kho'),
                    TileRow([
                      StatTile('Linh kiện', count('totalComponents'), CupertinoIcons.square_grid_2x2_fill,
                          AppColors.primary, onTap: () => onOpenTab(1)),
                      StatTile('Giá trị kho', money('stockValue'), CupertinoIcons.money_dollar_circle_fill,
                          AppColors.success, onTap: () => context.push('/inventory/reports')),
                    ]),
                    const SizedBox(height: 12),
                    TileRow([
                      StatTile('Tồn thấp', count('lowStockCount'), CupertinoIcons.chart_bar_fill,
                          low > 0 ? AppColors.danger : AppColors.success,
                          onTap: () => context.push('/reports/low-stock')),
                      StatTile('Bảo hành hết trong 30 ngày', warranty == null ? '…' : '${warranty.totalCount}',
                          CupertinoIcons.shield_lefthalf_fill,
                          (warranty?.totalCount ?? 0) > 0 ? AppColors.warning : AppColors.success,
                          onTap: () => context.push('/reports/warranty')),
                    ]),
                    const SectionCaption('Tháng này'),
                    TileRow([
                      StatTile('Phiếu nhập', count('receiptsThisMonth'), CupertinoIcons.tray_arrow_down_fill,
                          AppColors.indigo, onTap: () => onOpenTab(2)),
                      StatTile('Giá trị đã nhập', money('receiptAmountThisMonth'), CupertinoIcons.doc_text_fill,
                          AppColors.teal, onTap: () => onOpenTab(2)),
                    ]),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: LazySection<int>(
                  provider: openAuditCountProvider,
                  placeholderHeight: 44,
                  builder: (context, openAudits) {
                    if (openAudits == 0) return const SizedBox.shrink();
                    final user = ref.watch(sessionProvider).user;
                    final reviewer =
                        user?.can(Permissions.inventoryAuditApprove) == true && user?.hasRole(Roles.labStaff) != true;
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SectionCaption(reviewer ? 'Kiểm kê chờ duyệt' : 'Kiểm kê chưa xong'),
                      GroupedSection(children: [
                        GroupedRow(
                          leading: const SettingsIcon(CupertinoIcons.checkmark_rectangle_fill, AppColors.warning),
                          title: reviewer ? '$openAudits phiên chờ bạn duyệt' : '$openAudits phiên đang kiểm kê',
                          onTap: () => onOpenTab(3),
                        ),
                      ]),
                    ]);
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: LazySection<Paged<Json>>(
                  provider: lowStockPreviewProvider,
                  builder: (context, lowStock) {
                    if (lowStock.items.isEmpty) return const SizedBox.shrink();
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const SectionCaption('Tồn thấp'),
                      GroupedSection(
                        dividerIndent: 58,
                        children: [
                          for (final s in lowStock.items)
                            GroupedRow(
                              leading: const SettingsIcon(CupertinoIcons.chart_bar_fill, AppColors.danger),
                              title: s['componentName'] as String,
                              subtitle: '${s['available']} ${s['unit']} còn lại · tối thiểu ${s['minStock']}',
                              onTap: () => context.push('/reports/stock/${s['componentId']}', extra: s['componentName']),
                            ),
                          if (lowStock.totalCount > lowStock.items.length)
                            GroupedRow(
                              title: 'Xem tất cả ${lowStock.totalCount}',
                              titleColor: AppColors.primary,
                              onTap: () => context.push('/reports/low-stock'),
                            ),
                        ],
                      ),
                    ]);
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SectionCaption('Công cụ'),
                    GroupedSection(
                      dividerIndent: 58,
                      children: [
                        GroupedRow(
                          leading: const SettingsIcon(CupertinoIcons.search, AppColors.primary),
                          title: 'Tra cứu thiết bị',
                          subtitle: 'Tìm, chuyển tủ hoặc loại bỏ thiết bị',
                          onTap: () => context.push('/inventory/units'),
                        ),
                        GroupedRow(
                          leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.indigo),
                          title: 'Tồn theo linh kiện',
                          subtitle: 'Còn, đang mượn, mất · thẻ kho',
                          onTap: () => context.push('/reports/stock'),
                        ),
                        GroupedRow(
                          leading: const SettingsIcon(CupertinoIcons.chart_bar_alt_fill, AppColors.success),
                          title: 'Báo cáo kho',
                          subtitle: 'Giá trị, nhập kho, thất thoát, bảo hành',
                          onTap: () => context.push('/inventory/reports'),
                        ),
                        GroupedRow(
                          leading: const SettingsIcon(CupertinoIcons.exclamationmark_triangle_fill, AppColors.danger),
                          title: 'Sự cố thiết bị',
                          subtitle: 'Thiết bị hỏng, cháy, mất do nhân viên lab ghi nhận',
                          onTap: () => context.push('/issues/all'),
                        ),
                        GroupedRow(
                          leading: const SettingsIcon(CupertinoIcons.chart_pie_fill, AppColors.warning),
                          title: 'Báo cáo sự cố',
                          subtitle: 'Số sự cố, loại, thời gian xử lý',
                          onTap: () => context.push('/reports/issues'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
