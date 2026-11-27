import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/navigation.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';

class AppNotification {
  AppNotification({
    required this.id,
    required this.title,
    required this.refType,
    required this.refId,
    required this.isRead,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String? refType;
  final String? refId;
  final bool isRead;
  final DateTime createdAt;

  factory AppNotification.fromJson(Map<String, dynamic> json) => AppNotification(
    id: json['notificationId'] as String,
    title: json['title'] as String,
    refType: json['refType'] as String?,
    refId: json['refId'] as String?,
    isRead: json['isRead'] as bool,
    createdAt: parseDate(json['createdAt'])!,
  );
}

final unreadCountProvider = FutureProvider.autoDispose<int>((ref) async {
  final data = await ref.watch(apiProvider).get('/api/notifications/unread-count');
  return (data as Map<String, dynamic>)['unreadCount'] as int;
});

/// First page of the inbox; [unreadOnly] filters on the server so every page is full.
final notificationsProvider = FutureProvider.autoDispose.family<Paged<AppNotification>, bool>((ref, unreadOnly) {
  return _loadNotifications(ref.watch(apiProvider), unreadOnly, 1);
});

Future<Paged<AppNotification>> _loadNotifications(ApiClient api, bool unreadOnly, int page) {
  return api.getPaged(
    '/api/notifications/my',
    AppNotification.fromJson,
    query: {'isRead': unreadOnly ? false : null},
    page: page,
    size: kPageSize,
  );
}

/// Bell icon with the unread count, used in every area's app bar.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(unreadCountProvider).value ?? 0;
    return IconButton(
      onPressed: () async {
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const NotificationsScreen()));
        ref.invalidate(unreadCountProvider);
      },
      icon: Badge(isLabelVisible: count > 0, label: Text('$count'), child: const Icon(CupertinoIcons.bell)),
    );
  }
}

/// Inbox in the style of iOS Mail: All / Unread switch, rows grouped by day, blue dot for unread.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _unreadOnly = false;

  Future<void> _refresh() async {
    ref.invalidate(notificationsProvider);
    ref.invalidate(unreadCountProvider);
  }

  Future<void> _open(AppNotification n) async {
    if (!n.isRead) {
      try {
        await ref.read(apiProvider).post('/api/notifications/${n.id}/read');
      } catch (_) {}
      _refresh();
    }
    if (!mounted) return;
    final staff = ref.read(sessionProvider).user?.area == AppArea.labStaff;
    openReference(context, n.refType, n.refId, staff: staff, title: n.title);
  }

  Future<void> _readAll() async {
    await runAction(context, () async => ref.read(apiProvider).post('/api/notifications/read-all'));
    _refresh();
  }

  static String _day(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return 'Hôm nay';
    if (diff == 1) return 'Hôm qua';
    if (diff < 7) return 'Tuần này';
    return 'Trước đó';
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(notificationsProvider(_unreadOnly));
    final unread = ref.watch(unreadCountProvider).value ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Thông báo'),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.only(left: 8, right: 16),
            onPressed: unread == 0 ? null : _readAll,
            child: Text(
              'Đọc tất cả',
              style: AppText.body(color: unread == 0 ? const Color(0xFFC4C4C7) : AppColors.primary),
            ),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: CupertinoSlidingSegmentedControl<bool>(
              groupValue: _unreadOnly,
              onValueChanged: (v) {
                if (v != null) setState(() => _unreadOnly = v);
              },
              children: {
                false: const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Tất cả')),
                true: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(unread > 0 ? 'Chưa đọc ($unread)' : 'Chưa đọc'),
                ),
              },
            ),
          ),
          Expanded(
            child: AsyncBody<Paged<AppNotification>>(
              value: value,
              onRefresh: _refresh,
              builder: (page) {
                if (page.items.isEmpty) {
                  return ListView(
                    children: [
                      const SizedBox(height: 60),
                      EmptyView(
                        _unreadOnly ? 'Bạn đã đọc hết.' : 'Chưa có thông báo.',
                        icon: CupertinoIcons.bell_slash,
                      ),
                    ],
                  );
                }
                final api = ref.read(apiProvider);
                return PagedList<AppNotification>(
                  firstPage: page,
                  loadPage: (p) => _loadNotifications(api, _unreadOnly, p),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                  build: (items) {
                    final groups = <String, List<AppNotification>>{};
                    for (final n in items) {
                      groups.putIfAbsent(_day(n.createdAt), () => []).add(n);
                    }
                    return [
                      for (final entry in groups.entries) ...[
                        SectionCaption(entry.key),
                        GroupedSection(
                          dividerIndent: 70,
                          children: [for (final n in entry.value) _NotificationRow(n, onTap: () => _open(n))],
                        ),
                      ],
                    ];
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow(this.n, {required this.onTap});

  final AppNotification n;
  final VoidCallback onTap;

  static (IconData, Color, String) _kind(String? refType) => switch (refType) {
    'BorrowRequest' || 'BorrowApproval' => (CupertinoIcons.cube_box_fill, AppColors.success, 'Mượn linh kiện'),
    'BorrowExtension' => (CupertinoIcons.clock_fill, AppColors.warning, 'Gia hạn'),
    'Project' => (CupertinoIcons.folder_fill, AppColors.primary, 'Đề tài'),
    'Team' => (CupertinoIcons.person_2_fill, AppColors.indigo, 'Nhóm'),
    'Class' => (CupertinoIcons.book_fill, AppColors.primary, 'Lớp học'),
    'InventoryAudit' => (CupertinoIcons.checkmark_rectangle_fill, AppColors.warning, 'Kiểm kê'),
    _ => (CupertinoIcons.bell_fill, AppColors.neutral, 'SmartLabKit'),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, color, label) = _kind(n.refType);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 11, 12, 11),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 12,
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: n.isRead
                    ? null
                    : Container(
                        width: 9,
                        height: 9,
                        decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
                      ),
              ),
            ),
            const SizedBox(width: 6),
            SettingsIcon(icon, color, size: 32),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(label, style: AppText.footnote(weight: FontWeight.w600)),
                      ),
                      Text(timeAgo(n.createdAt), style: AppText.footnote()),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    n.title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body().copyWith(fontWeight: n.isRead ? FontWeight.w400 : FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
