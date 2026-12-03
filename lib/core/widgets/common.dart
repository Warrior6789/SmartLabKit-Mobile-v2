import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../api/api_client.dart';
import '../models.dart';
import '../theme.dart';

final _dateFormat = DateFormat('dd/MM/yyyy');
final _dateTimeFormat = DateFormat('HH:mm dd/MM/yyyy');

DateTime? parseDate(dynamic value) => value == null ? null : DateTime.parse(value as String).toLocal();

String formatDate(DateTime? value) => value == null ? '—' : _dateFormat.format(value);

String formatDateTime(DateTime? value) => value == null ? '—' : _dateTimeFormat.format(value);

String timeAgo(DateTime value) {
  final diff = DateTime.now().difference(value);
  if (diff.inMinutes < 1) return 'vừa xong';
  if (diff.inMinutes < 60) return '${diff.inMinutes} phút trước';
  if (diff.inHours < 24) return '${diff.inHours} giờ trước';
  if (diff.inDays < 7) return '${diff.inDays} ngày trước';
  return formatDate(value);
}

void showMessage(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? AppColors.danger : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
}

/// Closes the current page with [result]. When the page was opened directly (deep link, browser
/// refresh) there is nothing underneath to pop back to, so it goes Home instead.
void closePage(BuildContext context, [Object? result]) {
  if (context.canPop()) {
    context.pop(result);
  } else {
    context.go('/');
  }
}

/// Runs an API action, shows its error as a snackbar and returns false when it failed.
Future<bool> runAction(BuildContext context, Future<void> Function() action, {String? success}) async {
  try {
    await action();
    if (success != null && context.mounted) showMessage(context, success);
    return true;
  } on ApiException catch (e) {
    if (context.mounted) showMessage(context, e.message, error: true);
    return false;
  }
}

/// Tinted capsule for a status value (borrow, project, issue...).
const _viLabels = {
  'All': 'Tất cả', 'Active': 'Đang xử lý', 'Pending': 'Chờ duyệt', 'Awaiting lecturer': 'Chờ GV duyệt', 'Awaiting lab': 'Chờ lab xác nhận',
  'Approved': 'Đã duyệt', 'Ready': 'Sẵn sàng',
  'Borrowing': 'Đang mượn', 'Overdue': 'Quá hạn', 'Returned': 'Đã trả', 'Cancelled': 'Đã hủy', 'Rejected': 'Từ chối',
  'Draft': 'Nháp', 'Submitted': 'Đã gửi', 'Final': 'Bài cuối', 'Accepted': 'Chấp nhận', 'Confirmed': 'Đã xác nhận',
  'Open': 'Đang mở', 'Available': 'Sẵn có', 'Good': 'Tốt', 'Match': 'Khớp', 'Mismatch': 'Không khớp',
  'Unreadable': 'Không đọc được',
  'Completed': 'Hoàn tất', 'In progress': 'Đang kiểm', 'Issued': 'Đã giao', 'Borrowed': 'Đang mượn', 'Damaged': 'Hư hỏng',
  'Burnt': 'Cháy', 'Lost': 'Mất', 'Retired': 'Đã loại bỏ', 'To approve': 'Chờ duyệt', 'Final review': 'Chấm bài cuối',
  'Low stock': 'Tồn thấp', 'No photo': 'Chưa có ảnh', 'No team': 'Chưa có nhóm', 'Leader': 'Trưởng nhóm', 'Inactive': 'Ngừng dùng',
  '7 days': '7 ngày', '30 days': '30 ngày', '90 days': '90 ngày', '1 year': '1 năm',
};

/// Vietnamese text of a word the code also uses as an API value or filter key. Those stay in English in the code.
String viLabel(String value) {
  final counted = RegExp(r'^(.*) \((\d+)\)$').firstMatch(value);
  if (counted != null) return '${viLabel(counted[1]!)} (${counted[2]})';
  if (_viLabels.containsKey(value)) return _viLabels[value]!;
  if (value.startsWith('Last ')) return '${viLabel(value.substring(5))} qua';
  if (value.startsWith('Next ')) return '${viLabel(value.substring(5))} tới';
  if (value == 'Final Returned') return 'Bài cuối: bị trả lại';
  if (value.startsWith('Final ')) return 'Bài cuối: ${viLabel(value.substring(6)).toLowerCase()}';
  return value;
}

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});

  final String status;

  static Color colorOf(String status) {
    switch (status) {
      case 'Approved':
      case 'Returned':
      case 'Accepted':
      case 'Confirmed':
      case 'Available':
      case 'Good':
      case 'Match':
      case 'Completed':
        return AppColors.success;
      case 'Pending':
      case 'Awaiting lecturer':
      case 'Awaiting lab':
      case 'Submitted':
      case 'Open':
      case 'Ready':
      case 'In progress':
      case 'To approve':
      case 'Unreadable':
        return AppColors.warning;
      case 'Borrowing':
      case 'Issued':
      case 'Borrowed':
        return AppColors.primary;
      case 'Rejected':
      case 'Overdue':
      case 'Damaged':
      case 'Burnt':
      case 'Lost':
      case 'Mismatch':
        return AppColors.danger;
      default:
        return AppColors.neutral;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = colorOf(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
      child: Text(
        viLabel(status),
        style: AppText.footnote(color: color, weight: FontWeight.w600).copyWith(fontSize: 12),
      ),
    );
  }
}

/// Section header in the App Store style: bold title with an optional "See all" on the right.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 0, 8),
      child: Row(
        children: [
          Expanded(child: Text(text, style: AppText.title().copyWith(fontSize: 18))),
          ?trailing,
        ],
      ),
    );
  }
}

/// iOS grouped-list section header: small uppercase grey text above a [GroupedSection].
class SectionCaption extends StatelessWidget {
  const SectionCaption(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 6),
      child: Row(
        children: [
          Expanded(child: Text(text.toUpperCase(), style: AppText.footnote())),
          ?trailing,
        ],
      ),
    );
  }
}

/// iOS grouped-list section footer: small grey explanation under a [GroupedSection].
class SectionFooter extends StatelessWidget {
  const SectionFooter(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Text(text, style: AppText.footnote()),
    );
  }
}

/// White rounded block of rows separated by inset hairlines, like the iOS Settings app.
class GroupedSection extends StatelessWidget {
  const GroupedSection({super.key, required this.children, this.dividerIndent = 16});

  final List<Widget> children;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(indent: dividerIndent, height: 0.5),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// One row of a [GroupedSection]: optional leading, title, subtitle, trailing and a › chevron when tappable.
class GroupedRow extends StatelessWidget {
  const GroupedRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.chevron = true,
    this.titleColor,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Show › when tappable. Off for selection lists, which show a checkmark instead.
  final bool chevron;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 12)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(color: titleColor ?? AppColors.label),
                    ),
                    if (subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.footnote()),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              if (onTap != null && chevron)
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Icon(CupertinoIcons.chevron_forward, size: 17, color: Color(0xFFC4C4C7)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rounded-square colored icon, as used next to rows in iOS Settings.
class SettingsIcon extends StatelessWidget {
  const SettingsIcon(this.icon, this.color, {super.key, this.size = 30});

  final IconData icon;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(size * 0.23)),
      child: Icon(icon, color: Colors.white, size: size * 0.6),
    );
  }
}

/// Fades and slides its child up once, after [delay]. Used to stagger the sections of a screen.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.delay = Duration.zero});

  final Widget child;
  final Duration delay;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
  late final _curve = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(widget.delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

/// One entry of a [MoreMenu].
class MenuAction {
  const MenuAction(this.label, this.icon, this.onTap, {this.danger = false});

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
}

/// "⋯" button in the app bar opening an iOS action sheet with the less frequent actions of a screen.
class MoreMenu extends StatelessWidget {
  const MoreMenu(this.actions, {super.key});

  final List<MenuAction> actions;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    return IconButton(
      icon: const Icon(CupertinoIcons.ellipsis_circle),
      onPressed: () => showCupertinoModalPopup<void>(
        context: context,
        builder: (sheet) => CupertinoActionSheet(
          actions: [
            for (final a in actions)
              CupertinoActionSheetAction(
                isDestructiveAction: a.danger,
                onPressed: () {
                  Navigator.pop(sheet);
                  a.onTap();
                },
                child: Text(a.label),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(sheet),
            child: const Text('Huỷ'),
          ),
        ),
      ),
    );
  }
}

/// Main action(s) of a screen pinned to the bottom, side by side when there are two.
class BottomActions extends StatelessWidget {
  const BottomActions(this.children, {super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xF2F9F9F9),
        border: Border(top: BorderSide(color: AppColors.border, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: children[i]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: const TextStyle(color: AppColors.textMuted)),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }
}

class EmptyView extends StatelessWidget {
  const EmptyView(this.message, {super.key, this.icon = CupertinoIcons.tray});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 52, color: const Color(0xFFC7C7CC)),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: AppText.body(color: AppColors.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class ErrorView extends StatelessWidget {
  const ErrorView(this.error, {super.key, this.onRetry});

  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(CupertinoIcons.exclamationmark_circle, size: 48, color: AppColors.danger),
            const SizedBox(height: 12),
            Text(error.toString(), textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 8),
              TextButton(onPressed: onRetry, child: const Text('Thử lại')),
            ],
          ],
        ),
      ),
    );
  }
}

/// Page size of the infinite lists: the first page comes from a provider, the rest is loaded on scroll.
const kPageSize = 20;

/// Infinite scrolling list, iOS style: shows the first page (from a provider, so realtime invalidation and
/// pull-to-refresh keep working), loads the next page when the user nears the end, and shows a small spinner
/// at the bottom while loading. A new [firstPage] (provider reloaded) restarts from page 1.
///
/// [build] turns all loaded items into the list rows (so callers can group them, e.g. by day); the widget
/// appends the loading / retry footer. Use inside [AsyncBody], which supplies pull-to-refresh.
class PagedList<T> extends StatefulWidget {
  const PagedList({
    super.key,
    required this.firstPage,
    required this.loadPage,
    required this.build,
    this.header = const [],
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 24),
  });

  final Paged<T> firstPage;
  final Future<Paged<T>> Function(int page) loadPage;
  final List<Widget> Function(List<T> items) build;
  final List<Widget> header;
  final EdgeInsetsGeometry padding;

  @override
  State<PagedList<T>> createState() => _PagedListState<T>();
}

class _PagedListState<T> extends State<PagedList<T>> {
  final _scroll = ScrollController();
  late List<T> _items;
  late int _page;
  late bool _hasNext;
  bool _loading = false;
  Object? _error;

  /// Bumped on every reset so an answer for an older list is dropped.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _reset();
    _scroll.addListener(_maybeLoad);
  }

  @override
  void didUpdateWidget(covariant PagedList<T> old) {
    super.didUpdateWidget(old);
    if (!identical(old.firstPage, widget.firstPage)) setState(_reset);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reset() {
    _generation++;
    _items = [...widget.firstPage.items];
    _page = 1;
    _hasNext = widget.firstPage.hasNext;
    _loading = false;
    _error = null;
  }

  /// Loads the next page when the end is close, or when the rows do not fill the screen yet.
  void _maybeLoad() {
    if (!_hasNext || _loading || _error != null || !_scroll.hasClients) return;
    final p = _scroll.position;
    if (p.maxScrollExtent - p.pixels < 600) _loadMore();
  }

  Future<void> _loadMore() async {
    final generation = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final next = await widget.loadPage(_page + 1);
      if (!mounted || generation != _generation) return;
      setState(() {
        _page = next.pageNumber;
        _hasNext = next.hasNext && next.items.isNotEmpty;
        _items.addAll(next.items);
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // A short first page may not scroll at all: check again once laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeLoad();
    });
    return ListView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: widget.padding,
      children: [
        ...widget.header,
        ...widget.build(_items),
        if (_loading)
          const Padding(padding: EdgeInsets.all(20), child: CupertinoActivityIndicator())
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: CupertinoButton(
              onPressed: _loadMore,
              child: Text('Không tải được thêm · Thử lại', style: AppText.subhead(color: AppColors.primary)),
            ),
          )
        else if (!_hasNext && _items.length > kPageSize)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('${_items.length} mục', textAlign: TextAlign.center, style: AppText.footnote()),
          ),
      ],
    );
  }
}

/// Renders an AsyncValue with shared loading / error views and pull-to-refresh.
class AsyncBody<T> extends ConsumerWidget {
  const AsyncBody({super.key, required this.value, required this.builder, required this.onRefresh});

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return value.when(
      // Keep showing the current data while a realtime change reloads it in the background.
      skipLoadingOnReload: true,
      data: (data) => RefreshIndicator.adaptive(onRefresh: onRefresh, child: builder(data)),
      loading: () => const Center(child: CupertinoActivityIndicator(radius: 13)),
      error: (e, _) => ErrorView(e, onRetry: onRefresh),
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, this.url, this.radius = 24});

  final String name;
  final String? url;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final initials = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).map((p) => p[0]).take(2).join();
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xFFA2A2A8),
      foregroundImage: url == null ? null : NetworkImage(url!),
      child: Text(
        initials.toUpperCase(),
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: radius * 0.75),
      ),
    );
  }
}

/// Rounded filter capsule, blue when selected (iOS replacement for a Material chip).
class FilterPill extends StatelessWidget {
  const FilterPill(this.label, {super.key, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(0, 32),
        borderRadius: BorderRadius.circular(16),
        color: selected ? AppColors.primary : Colors.white,
        onPressed: onTap,
        child: Text(
          viLabel(label),
          style: AppText.subhead(color: selected ? Colors.white : AppColors.label)
              .copyWith(fontWeight: selected ? FontWeight.w600 : FontWeight.w400),
        ),
      ),
    );
  }
}

/// Horizontal row of [FilterPill]s.
class FilterBar extends StatelessWidget {
  const FilterBar({super.key, required this.labels, required this.selected, required this.onSelected});

  final List<String> labels;
  final String selected;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        children: [
          for (final l in labels) FilterPill(l, selected: l == selected, onTap: () => onSelected(l)),
        ],
      ),
    );
  }
}

/// One choice of [pickOption].
class SheetOption<T> {
  const SheetOption(this.label, this.value, {this.danger = false});

  final String label;
  final T value;
  final bool danger;
}

/// iOS action sheet with [options]; returns the chosen value, or null when cancelled.
Future<T?> pickOption<T>(BuildContext context, {String? title, String? message, required List<SheetOption<T>> options}) {
  return showCupertinoModalPopup<T>(
    context: context,
    builder: (sheet) => CupertinoActionSheet(
      title: title == null ? null : Text(title),
      message: message == null ? null : Text(message),
      actions: [
        for (final o in options)
          CupertinoActionSheetAction(
            isDestructiveAction: o.danger,
            onPressed: () => Navigator.pop(sheet, o.value),
            child: Text(o.label),
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        isDefaultAction: true,
        onPressed: () => Navigator.pop(sheet),
        child: const Text('Huỷ'),
      ),
    ),
  );
}

/// iOS date wheel in a bottom popup with Cancel / Done. Returns the picked day, or null when cancelled.
Future<DateTime?> pickDate(
  BuildContext context, {
  required DateTime initial,
  required DateTime minimum,
  required DateTime maximum,
  String title = '',
}) {
  var value = initial;
  return showCupertinoModalPopup<DateTime>(
    context: context,
    builder: (sheet) => Container(
      height: 300,
      color: CupertinoColors.systemBackground.resolveFrom(sheet),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Row(
              children: [
                CupertinoButton(onPressed: () => Navigator.pop(sheet), child: const Text('Huỷ')),
                Expanded(child: Text(title, textAlign: TextAlign.center, style: AppText.headline())),
                CupertinoButton(
                  onPressed: () => Navigator.pop(sheet, DateTime(value.year, value.month, value.day)),
                  child: const Text('Xong', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ],
            ),
            Expanded(
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.date,
                initialDateTime: initial,
                minimumDate: minimum,
                maximumDate: maximum,
                onDateTimeChanged: (d) => value = d,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Label on the left, value in grey on the right, for read-only rows of a [GroupedSection].
class ValueRow extends StatelessWidget {
  const ValueRow(this.label, this.value, {super.key, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // Label and value share the row; the value hugs the right edge (Align fills its half of the row).
    return GroupedRow(
      title: label,
      trailing: Flexible(
        child: Align(
          alignment: Alignment.centerRight,
          child: Text(value, textAlign: TextAlign.right, style: AppText.body(color: color ?? AppColors.textMuted)),
        ),
      ),
    );
  }
}

/// Yes / no confirmation as an iOS alert. Returns true only when the user confirms.
Future<bool> confirmAction(
  BuildContext context,
  String message, {
  String confirm = 'Đồng ý',
  String cancel = 'Huỷ',
}) async {
  final ok = await showCupertinoDialog<bool>(
    context: context,
    builder: (context) => CupertinoAlertDialog(
      content: Text(message, style: const TextStyle(fontSize: 15)),
      actions: [
        CupertinoDialogAction(onPressed: () => Navigator.pop(context, false), child: Text(cancel)),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(context, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Asks for a free-text reason (reject, cancel...) in an iOS alert. Returns null when dismissed.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String label,
  bool required = true,
  String confirm = 'Xác nhận',
}) {
  final controller = TextEditingController();
  // Shown under the field when a required text is left empty, so the button never looks stuck.
  String? error;
  return showCupertinoDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => CupertinoAlertDialog(
        title: Text(title),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CupertinoTextField(
                controller: controller,
                autofocus: true,
                placeholder: label,
                minLines: 2,
                maxLines: 4,
                onChanged: (_) {
                  if (error != null) setState(() => error = null);
                },
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(error!, style: AppText.footnote(color: AppColors.danger)),
                ),
            ],
          ),
        ),
        actions: [
          CupertinoDialogAction(onPressed: () => Navigator.pop(context), child: const Text('Huỷ')),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () {
              final text = controller.text.trim();
              if (required && text.isEmpty) {
                setState(() => error = 'Vui lòng nhập ${label.toLowerCase()}');
                return;
              }
              Navigator.pop(context, text);
            },
            child: Text(confirm),
          ),
        ],
      ),
    ),
  );
}

/// 6 bước đồng bộ với Web: Lập nhóm → Đăng ký đề tài → GV duyệt đề tài → Lab duyệt đơn → Nhận linh kiện → Nộp bài cuối.
class ProjectStepTrack extends StatelessWidget {
  const ProjectStepTrack({super.key, required this.step, this.failedStep});

  /// Where [p] stands: completed steps (0..6), plus the step that was sent back (rejected / final returned).
  factory ProjectStepTrack.of(Project p) {
    final live = p.borrowRequests
        .where((b) => b.status != 'Cancelled' && b.status != 'Rejected')
        .toList();
    const receivedStatuses = {'Borrowing', 'Overdue', 'Returned'};
    const labAcceptedStatuses = {'Ready', 'Borrowing', 'Overdue', 'Returned'};
    final allLabAccepted = live.isEmpty || live.every((b) => labAcceptedStatuses.contains(b.status));
    final received = live.isEmpty || live.any((b) => receivedStatuses.contains(b.status));

    final int step;
    if (p.status == 'Approved') {
      if (!allLabAccepted) {
        step = 3;
      } else if (!received) {
        step = 4;
      } else if (p.finalStatus == 'Accepted') {
        step = 6;
      } else {
        step = 5;
      }
    } else if (p.status == 'Submitted') {
      step = 2;
    } else {
      // Đã có đề tài nên bước 0 (Lập nhóm) đã xong; đang ở bước 1 (Đăng ký đề tài).
      step = 1;
    }

    final failed = p.status == 'Rejected' ? 1 : (p.finalStatus == 'Returned' ? 5 : null);
    return ProjectStepTrack(step: step, failedStep: failed);
  }

  final int step;
  final int? failedStep;

  static const _labels = [
    'Lập nhóm',
    'Đăng ký đề tài',
    'GV duyệt đề tài',
    'Lab duyệt đơn',
    'Nhận linh kiện',
    'Nộp bài cuối',
  ];

  @override
  Widget build(BuildContext context) {
    const idle = Color(0xFFD1D1D6);
    Color colorOf(int i) {
      if (i == failedStep) return AppColors.danger;
      if (i < step) return AppColors.success;
      if (i == step) return AppColors.primary;
      return idle;
    }

    Widget dot(int i) {
      final done = i < step && i != failedStep;
      final failed = i == failedStep;
      return Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: done || failed ? colorOf(i) : Colors.white,
          shape: BoxShape.circle,
          border: Border.all(color: colorOf(i), width: 2),
        ),
        child: done
            ? const Icon(CupertinoIcons.checkmark, size: 10, color: Colors.white)
            : failed
            ? const Icon(CupertinoIcons.xmark, size: 10, color: Colors.white)
            : null,
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              for (var i = 0; i < _labels.length; i++) ...[
                if (i > 0)
                  Expanded(
                    child: Container(
                      height: 2,
                      color: i < step && i != failedStep
                          ? AppColors.success
                          : i == step && i != failedStep
                          ? AppColors.primary
                          : idle,
                    ),
                  ),
                dot(i),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < _labels.length; i++)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: Text(
                    _labels[i],
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: AppText.footnote(
                      color: i <= step || i == failedStep ? colorOf(i) : AppColors.textMuted,
                      weight: i == step || i == failedStep ? FontWeight.w600 : FontWeight.w400,
                    ).copyWith(fontSize: 9.5, height: 1.2),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// A section that fetches [provider] only when it is built. Inside a lazy list (ListView with
/// `scrollCacheExtent: ScrollCacheExtent.pixels(0)`) that is when the user scrolls to it, so screens
/// load what is on screen first. Shows a white placeholder of [placeholderHeight] while loading.
class LazySection<T> extends ConsumerWidget {
  const LazySection({super.key, required this.provider, required this.builder, this.placeholderHeight = 120});

  final ProviderListenable<AsyncValue<T>> provider;
  final Widget Function(BuildContext context, T data) builder;
  final double placeholderHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final child = ref.watch(provider).when(
          skipLoadingOnReload: true,
          loading: () => GroupedSection(
            key: const ValueKey('loading'),
            children: [SizedBox(height: placeholderHeight, child: const Center(child: CupertinoActivityIndicator()))],
          ),
          error: (e, _) => GroupedSection(
            key: const ValueKey('error'),
            children: [Padding(padding: const EdgeInsets.all(16), child: Text('$e', style: AppText.subhead()))],
          ),
          data: (d) => KeyedSubtree(key: const ValueKey('data'), child: builder(context, d)),
        );
    // passthrough: the default layout's Stack loosens the width, so a short empty-state card
    // shrank to its text instead of spanning the screen like the other cards.
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        fit: StackFit.passthrough,
        children: [...previous, ?current],
      ),
      child: child,
    );
  }
}
