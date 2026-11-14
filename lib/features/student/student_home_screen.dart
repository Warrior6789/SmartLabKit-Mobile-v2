import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';
import '../teams/team_screens.dart';

final activeBorrowsProvider = FutureProvider.autoDispose<List<BorrowRequest>>((ref) async {
  final api = ref.watch(apiProvider);
  final borrowing = await api.getPaged('/api/borrow-requests/my', BorrowRequest.new, query: {'status': 'Borrowing'});
  final ready = await api.getPaged('/api/borrow-requests/my', BorrowRequest.new, query: {'status': 'Ready'});
  final overdue = await api.getPaged('/api/borrow-requests/my', BorrowRequest.new, query: {'overdue': true});
  final byId = <String, BorrowRequest>{};
  for (final r in [...overdue.items, ...ready.items, ...borrowing.items]) {
    byId.putIfAbsent(r.id, () => r);
  }
  return byId.values.toList();
});

/// For each class of the student: their team there (if any) and that team's project (if any).
class _ClassProject {
  const _ClassProject(this.classInfo, this.team, this.project, {required this.iAmLeader});

  final ClassInfo classInfo;
  final Team? team;
  final Project? project;
  final bool iAmLeader;
}

final myProjectsProvider = FutureProvider.autoDispose<List<_ClassProject>>((ref) async {
  final studentCode = ref.watch(sessionProvider).user?.studentCode;
  final classes = await ref.watch(myClassesProvider.future);
  return Future.wait(
    classes.map((c) async {
      final team = await ref.watch(myTeamProvider(c.id).future);
      if (team == null) return _ClassProject(c, null, null, iAmLeader: false);
      final projects = await ref.watch(classProjectsProvider(c.id).future);
      final me = team.memberByCode(studentCode);
      return _ClassProject(
        c,
        team,
        projects.where((p) => p.teamId == team.id).firstOrNull,
        iAmLeader: me != null && me.studentProfileId == team.leaderId,
      );
    }),
  );
});

/// Issues are reported per borrowed unit from the borrow detail, so pick the request first.
void _reportIssue(BuildContext context, List<BorrowRequest> borrows) {
  final onLoan = borrows.where((r) => r.status == 'Borrowing' || r.isOverdue).toList();
  if (onLoan.isEmpty) {
    showMessage(context, 'Bạn không có đồ đang mượn để báo.');
    return;
  }
  void open(BorrowRequest r) {
    context.push('/borrow/${r.id}');
    showMessage(context, 'Bấm vào món hỏng hoặc mất để báo.');
  }

  if (onLoan.length == 1) return open(onLoan.single);
  showCupertinoModalPopup<void>(
    context: context,
    builder: (sheet) => CupertinoActionSheet(
      title: const Text('Chọn đơn mượn nào?'),
      actions: [
        for (final r in onLoan)
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(sheet);
              open(r);
            },
            child: Text(r.projectTitle ?? '#${r.requestCode}'),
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

class StudentHomeScreen extends ConsumerWidget {
  const StudentHomeScreen({super.key, this.onOpenTab});

  /// Switches the bottom tab (index in the student area) for "See all" links and shortcuts.
  final ValueChanged<int>? onOpenTab;

  static const _componentsTab = 1;
  static const _borrowTab = 2;
  static const _projectTab = 3;
  static const _profileTab = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final borrows = ref.watch(activeBorrowsProvider);
    final invitations = (ref.watch(invitationsProvider).value ?? []).where((i) => i.status == 'Pending').toList();
    final overdue = borrows.value?.where((r) => r.isOverdue).toList() ?? const <BorrowRequest>[];
    final projects = ref.watch(myProjectsProvider);
    final dates = ref.watch(semesterDatesProvider).value;

    Future<void> refresh() async {
      ref.invalidate(activeBorrowsProvider);
      ref.invalidate(myClassesProvider);
      ref.invalidate(myTeamProvider);
      ref.invalidate(classProjectsProvider);
      ref.invalidate(myProjectsProvider);
      ref.invalidate(invitationsProvider);
      ref.invalidate(unreadCountProvider);
      ref.invalidate(semesterDatesProvider);
      await Future.wait([
        ref.read(activeBorrowsProvider.future).catchError((_) => <BorrowRequest>[]),
        ref.read(myClassesProvider.future).catchError((_) => <ClassInfo>[]),
      ]);
    }

    void openTab(int i) {
      HapticFeedback.selectionClick();
      onOpenTab?.call(i);
    }

    return Scaffold(
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          slivers: [
            SliverSafeArea(
              bottom: false,
              sliver: SliverToBoxAdapter(
                child: _Header(user: user, onAvatar: () => openTab(_profileTab)),
              ),
            ),
            CupertinoSliverRefreshControl(onRefresh: refresh),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              sliver: SliverList.list(
                children: [
                  FadeSlideIn(
                    child: Row(
                      children: [
                        _Stat(
                          icon: CupertinoIcons.cube_box_fill,
                          color: AppColors.primary,
                          label: 'Đang mượn',
                          value: borrows.value?.where((r) => r.status == 'Borrowing' || r.isOverdue).length.toString(),
                          onTap: () => openTab(_borrowTab),
                        ),
                        const SizedBox(width: 10),
                        _Stat(
                          icon: CupertinoIcons.clock_fill,
                          color: overdue.isEmpty ? AppColors.success : AppColors.danger,
                          label: 'Quá hạn',
                          value: borrows.hasValue ? overdue.length.toString() : null,
                          onTap: () => openTab(_borrowTab),
                        ),
                        const SizedBox(width: 10),
                        _Stat(
                          icon: CupertinoIcons.folder_fill,
                          color: AppColors.indigo,
                          label: 'Đề tài',
                          value: projects.hasValue
                              ? projects.value!.where((p) => p.project != null).length.toString()
                              : null,
                          onTap: () => openTab(_projectTab),
                        ),
                      ],
                    ),
                  ),
                  if (overdue.isNotEmpty || invitations.isNotEmpty) const SizedBox(height: 14),
                  for (final r in overdue)
                    _Alert(
                      color: AppColors.danger,
                      icon: CupertinoIcons.exclamationmark_triangle_fill,
                      title: 'Quá hạn · #${r.requestCode}',
                      text: 'Hạn ${formatDate(r.dueDate)}. Hãy trả đồ tại ${r.roomName}.',
                      onTap: () => context.push('/borrow/${r.id}'),
                    ),
                  if (invitations.isNotEmpty)
                    _Alert(
                      color: AppColors.primary,
                      icon: CupertinoIcons.person_2_fill,
                      title: '${invitations.length} lời mời vào nhóm',
                      text: 'Từ ${invitations.map((i) => i.teamName).join(', ')}',
                      onTap: () async {
                        await context.push('/team-invitations');
                        refresh();
                      },
                    ),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 60),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Without a project the Get started card carries its own title and next action.
                        if (projects.value?.any((p) => p.project != null) ?? false)
                          SectionTitle(
                            'Đề tài của tôi',
                            trailing: onOpenTab == null
                                ? null
                                : CupertinoButton(
                                    padding: EdgeInsets.zero,
                                    minimumSize: const Size(44, 32),
                                    onPressed: () => openTab(_projectTab),
                                    child: Text('Xem tất cả', style: AppText.body(color: AppColors.primary)),
                                  ),
                          )
                        else
                          const SizedBox(height: 16),
                        projects.when(
                          // Keep showing the current data while a realtime change reloads it in the background.
                          skipLoadingOnReload: true,
                          loading: () => const _LoadingGroup(),
                          error: (e, _) => ErrorView(e, onRetry: refresh),
                          data: (list) {
                            // Home shows what is going on: unfinished projects of the past year's semesters,
                            // the current semester (the one the Project tab opens on) first, then newest first.
                            // An unfinished project of a semester that just ended is still work in progress.
                            // Finished and older ones are under "Xem tất cả".
                            final view = semesterView([for (final p in list) p.classInfo], dates, null);
                            final recent = [
                              if (view.grouped == null) view.shown,
                              for (final s in view.pills)
                                if (s != kAllSemestersPill && s != kOlderSemestersPill && s != view.shown) s,
                            ];
                            final current = view.grouped == null
                                ? list.where((p) => p.classInfo.semesterCode == view.shown).toList()
                                : const <_ClassProject>[];
                            final active = list
                                .where((p) =>
                                    p.project != null &&
                                    p.project!.finalStatus != 'Accepted' &&
                                    recent.contains(p.classInfo.semesterCode))
                                .toList()
                              ..sort((a, b) => recent
                                  .indexOf(a.classInfo.semesterCode)
                                  .compareTo(recent.indexOf(b.classInfo.semesterCode)));
                            if (active.isNotEmpty) {
                              // Only the most pressing one; the others are a tap away in the Project tab.
                              return Column(children: [
                                _ProjectWidget(active.first),
                                if (active.length > 1)
                                  _MoreProjects(
                                    count: active.length - 1,
                                    onOpen: onOpenTab == null ? null : () => openTab(_projectTab),
                                  ),
                              ]);
                            }
                            final done = list.where((p) => p.project != null).length;
                            if (done > 0) {
                              return _AllDone(count: done, onOpen: onOpenTab == null ? null : () => openTab(_projectTab));
                            }
                            return _GettingStarted(current.firstOrNull ?? list.firstOrNull);
                          },
                        ),
                      ],
                    ),
                  ),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 100),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 18),
                      child: Row(
                        children: [
                          _RoundAction(
                            icon: CupertinoIcons.exclamationmark_triangle_fill,
                            color: AppColors.danger,
                            label: 'Báo sự cố',
                            onTap: () => _reportIssue(context, borrows.value ?? const []),
                          ),
                          _RoundAction(
                            icon: CupertinoIcons.person_2_fill,
                            color: AppColors.primary,
                            label: 'Lời mời',
                            badge: invitations.length,
                            onTap: () async {
                              await context.push('/team-invitations');
                              refresh();
                            },
                          ),
                          _RoundAction(
                            icon: CupertinoIcons.doc_text_fill,
                            color: AppColors.warning,
                            label: 'Báo cáo của tôi',
                            onTap: () => context.push('/issues/mine'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  FadeSlideIn(
                    delay: const Duration(milliseconds: 120),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionTitle(
                          'Đơn đang xử lý',
                          trailing: onOpenTab == null
                              ? null
                              : CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(44, 32),
                                  onPressed: () => openTab(_borrowTab),
                                  child: Text('Xem tất cả', style: AppText.body(color: AppColors.primary)),
                                ),
                        ),
                        borrows.when(
                          // Keep showing the current data while a realtime change reloads it in the background.
                          skipLoadingOnReload: true,
                          loading: () => const _LoadingGroup(),
                          error: (e, _) => ErrorView(e, onRetry: refresh),
                          data: (list) => list.isEmpty
                              ? _EmptyGroup(
                                  icon: CupertinoIcons.cube_box,
                                  text: 'Bạn không có đồ đang mượn.',
                                  action: onOpenTab == null ? null : 'Xem linh kiện',
                                  onAction: () => openTab(_componentsTab),
                                )
                              : _BorrowWidget(_mostUrgent(list)),
                        ),
                      ],
                    ),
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

/// App Store "Today" style header: date caption, large title, avatar and bell on the right.
class _Header extends StatelessWidget {
  const _Header({required this.user, required this.onAvatar});

  final CurrentUser user;
  final VoidCallback onAvatar;

  @override
  Widget build(BuildContext context) {
    final date = formatDate(DateTime.now());

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(date, style: AppText.footnote(weight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text('Chào ${user.fullName.trim()}', maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.largeTitle()),
              ],
            ),
          ),
          const IconTheme(
            data: IconThemeData(color: AppColors.primary),
            child: NotificationBell(),
          ),
          GestureDetector(
            onTap: onAvatar,
            child: Padding(
              padding: const EdgeInsets.only(left: 4, right: 4, bottom: 4),
              child: Avatar(name: user.fullName, url: user.avatarUrl, radius: 18),
            ),
          ),
        ],
      ),
    );
  }
}

/// The borrow to show on Home: overdue first, then the one due soonest.
BorrowRequest _mostUrgent(List<BorrowRequest> list) {
  final sorted = [...list]
    ..sort((a, b) {
      if (a.isOverdue != b.isOverdue) return a.isOverdue ? -1 : 1;
      return a.dueDate.compareTo(b.dueDate);
    });
  return sorted.first;
}

/// Control Center style round button with a label underneath and an optional red count.
class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.icon,
    required this.color,
    required this.label,
    required this.onTap,
    this.badge = 0,
  });

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: _Pressable(
        onTap: onTap,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: Icon(icon, color: color, size: 24),
                ),
                if (badge > 0)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 20),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.danger,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.background, width: 2),
                      ),
                      child: Text(
                        '$badge',
                        textAlign: TextAlign.center,
                        style: AppText.footnote(color: Colors.white, weight: FontWeight.w700).copyWith(fontSize: 11),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: AppText.footnote(color: AppColors.label, weight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shrinks its child a little while pressed, with a light haptic tap.
class _Pressable extends StatefulWidget {
  const _Pressable({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) return widget.child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTap!();
      },
      child: AnimatedScale(scale: _down ? 0.94 : 1, duration: const Duration(milliseconds: 120), child: widget.child),
    );
  }
}

/// Health-app style summary tile: colored icon + label, the value underneath. Opens its tab on tap.
class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.color, required this.label, required this.value, this.onTap});

  final IconData icon;
  final Color color;
  final String label;

  /// A number ("3") or a short word ("Draft"); null while loading.
  final String? value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isNumber = value != null && int.tryParse(value!) != null;
    return Expanded(
      child: _Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 15, color: color),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.footnote(color: color, weight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: value == null
                    ? const SizedBox(
                        height: 34,
                        child: Align(alignment: Alignment.centerLeft, child: CupertinoActivityIndicator()),
                      )
                    : SizedBox(
                        key: ValueKey(value),
                        height: 34,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            value!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: isNumber
                                ? AppText.largeTitle().copyWith(fontSize: 24, height: 1.2, letterSpacing: 0)
                                : AppText.headline().copyWith(fontSize: 16),
                          ),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Notification-style card for overdue items and invitations.
class _Alert extends StatelessWidget {
  const _Alert({required this.color, required this.icon, required this.title, required this.text, this.onTap});

  final Color color;
  final IconData icon;
  final String title;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GroupedSection(
        children: [
          GroupedRow(leading: SettingsIcon(icon, color, size: 34), title: title, subtitle: text, onTap: onTap),
        ],
      ),
    );
  }
}

class _EmptyGroup extends StatelessWidget {
  const _EmptyGroup({required this.icon, required this.text, this.action, this.onAction});

  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Column(
        children: [
          Icon(icon, size: 36, color: const Color(0xFFC7C7CC)),
          const SizedBox(height: 8),
          Text(text, textAlign: TextAlign.center, style: AppText.subhead()),
          if (action != null && onAction != null)
            CupertinoButton(
              onPressed: onAction,
              child: Text(action!, style: AppText.body(color: AppColors.primary)),
            )
          else
            const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _LoadingGroup extends StatelessWidget {
  const _LoadingGroup();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 72,
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: const Center(child: CupertinoActivityIndicator()),
    );
  }
}

/// White widget-style card shared by the borrow and class cards: tappable, shrinks a little while pressed.
class _WidgetCard extends StatefulWidget {
  const _WidgetCard({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  State<_WidgetCard> createState() => _WidgetCardState();
}

class _WidgetCardState extends State<_WidgetCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.97 : 1,
          duration: const Duration(milliseconds: 120),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              boxShadow: const [BoxShadow(color: Color(0x0A000000), blurRadius: 12, offset: Offset(0, 3))],
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Borrow request as a card: title + status, items and room, then a countdown bar to the due date.
class _BorrowWidget extends StatelessWidget {
  const _BorrowWidget(this.r);

  final BorrowRequest r;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final start = r.borrowDate ?? r.approvedAt ?? r.requestDate;
    final totalDays = r.dueDate.difference(start).inHours / 24;
    final daysLeft = r.dueDate.difference(now).inHours / 24;
    final progress = totalDays <= 0 ? 1.0 : (1 - daysLeft / totalDays).clamp(0.0, 1.0);
    final isReady = r.status == 'Ready';
    final barColor = r.isOverdue
        ? AppColors.danger
        : daysLeft <= 2
        ? AppColors.warning
        : AppColors.primary;
    final left = daysLeft.ceil();
    final countdown = r.isOverdue
        ? 'Quá hạn ${(-daysLeft).ceil()} ngày'
        : left <= 0
        ? 'Hết hạn hôm nay'
        : 'Còn $left ngày';

    return _WidgetCard(
      onTap: () => context.push('/borrow/${r.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SettingsIcon(CupertinoIcons.cube_box_fill, barColor, size: 32),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.projectTitle ?? '#${r.requestCode}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.headline(),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '${r.itemCount} món · ${r.roomName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.footnote(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              StatusBadge(r.displayStatus),
            ],
          ),
          const SizedBox(height: 14),
          if (isReady)
            Row(
              children: [
                const Icon(CupertinoIcons.hand_raised_fill, size: 14, color: AppColors.warning),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Sẵn sàng nhận tại ${r.roomName}',
                    style: AppText.footnote(color: AppColors.label, weight: FontWeight.w500),
                  ),
                ),
              ],
            )
          else ...[
            Row(
              children: [
                Text(
                  'Hạn ${formatDate(r.dueDate)}',
                  style: AppText.footnote(color: AppColors.label, weight: FontWeight.w500),
                ),
                const Spacer(),
                Text(
                  countdown,
                  style: AppText.footnote(color: barColor, weight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: progress),
                duration: const Duration(milliseconds: 700),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) =>
                    LinearProgressIndicator(value: v, minHeight: 6, color: barColor, backgroundColor: AppColors.fill),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Project card: status, a 4-step progress track and what to do next.
class _ProjectWidget extends StatelessWidget {
  const _ProjectWidget(this.cp);

  final _ClassProject cp;

  @override
  Widget build(BuildContext context) {
    final p = cp.project!;
    final rejected = p.status == 'Rejected';

    final (Color tone, IconData icon, String next) = switch (p.status) {
      'Draft' => (
        AppColors.primary,
        CupertinoIcons.pencil,
        cp.iAmLeader ? 'Hoàn thiện thông tin rồi gửi duyệt.' : 'Trưởng nhóm sẽ gửi duyệt.',
      ),
      'Submitted' => (
        AppColors.warning,
        CupertinoIcons.hourglass,
        'Đang chờ ${cp.classInfo.instructorName ?? 'giảng viên'} duyệt.',
      ),
      'Rejected' => (
        AppColors.danger,
        CupertinoIcons.arrow_uturn_left,
        'Bị trả lại${p.reviewedByName == null ? '' : ' bởi ${p.reviewedByName}'}: ${p.reviewComment ?? 'xem chi tiết'}',
      ),
      _ => switch (p.finalStatus) {
        'Pending' => (AppColors.warning, CupertinoIcons.hourglass, 'Bài cuối đang được chấm.'),
        'Accepted' => (AppColors.success, CupertinoIcons.checkmark_seal_fill, 'Bài cuối đã được chấp nhận. Làm tốt lắm!'),
        'Returned' => (
          AppColors.danger,
          CupertinoIcons.arrow_uturn_left,
          'Bài cuối bị trả lại: ${p.finalComment ?? 'xem chi tiết'}',
        ),
        _ => (
          AppColors.success,
          CupertinoIcons.checkmark_circle_fill,
          'Đã duyệt. Hãy nhận linh kiện và nộp bài cuối khi xong.',
        ),
      },
    };

    return _WidgetCard(
      onTap: () => context.push('/projects/${p.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SettingsIcon(CupertinoIcons.folder_fill, rejected ? AppColors.danger : AppColors.primary, size: 32),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.headline()),
                    const SizedBox(height: 1),
                    Text(
                      [p.teamName ?? cp.team?.teamName, cp.classInfo.classCode].whereType<String>().join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.footnote(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              StatusBadge(p.status),
            ],
          ),
          const SizedBox(height: 16),
          ProjectStepTrack.of(p),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(icon, size: 14, color: tone),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    next,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.footnote(color: AppColors.label, weight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Line under the Home project card when more projects are running: how many, and a way to the Project tab.
class _MoreProjects extends StatelessWidget {
  const _MoreProjects({required this.count, this.onOpen});

  final int count;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(0, 36),
      onPressed: onOpen,
      child: Row(
        children: [
          Expanded(
            child: Text('Còn $count đề tài đang làm khác', style: AppText.subhead(color: AppColors.primary)),
          ),
          if (onOpen != null) const Icon(CupertinoIcons.chevron_forward, size: 14, color: AppColors.primary),
        ],
      ),
    );
  }
}

/// Home when every project of the student is finished or belongs to another semester: one line to the Project tab.
class _AllDone extends StatelessWidget {
  const _AllDone({required this.count, this.onOpen});

  final int count;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return _WidgetCard(
      onTap: onOpen ?? () {},
      child: Row(
        children: [
          const SettingsIcon(CupertinoIcons.checkmark_seal_fill, AppColors.success, size: 32),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Không có đề tài đang làm', style: AppText.headline()),
                const SizedBox(height: 1),
                Text('$count đề tài đã xong hoặc ở kỳ khác', style: AppText.footnote()),
              ],
            ),
          ),
          if (onOpen != null) const Icon(CupertinoIcons.chevron_forward, size: 16, color: AppColors.textMuted),
        ],
      ),
    );
  }
}

/// Checklist for students without a project yet, with the one action that moves them forward.
class _GettingStarted extends ConsumerWidget {
  const _GettingStarted(this.cp);

  /// First class of the student, or null when they are in no class.
  final _ClassProject? cp;

  void _refreshProjects(WidgetRef ref) {
    ref.invalidate(myTeamProvider);
    ref.invalidate(classProjectsProvider);
    ref.invalidate(myProjectsProvider);
  }

  /// Opens the New Team page (which also links to pending invitations), then refreshes Home.
  Future<void> _setUpTeam(BuildContext context, WidgetRef ref, String classId) async {
    await context.push('/classes/$classId/team/new');
    _refreshProjects(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cp = this.cp;
    // Classes are imported by the admin, so there is nothing for the student to do until that happens.
    if (cp == null) {
      return const _EmptyGroup(
        icon: CupertinoIcons.book,
        text: 'Bạn chưa thuộc lớp nào. Đề tài bắt đầu khi bạn được thêm vào lớp.',
      );
    }
    final team = cp.team;
    final steps = [
      ('Lập nhóm', 'Tạo nhóm hoặc chấp nhận lời mời.', team != null),
      ('Tạo đề tài', 'Trưởng nhóm viết đề tài và chọn linh kiện.', false),
      ('Được duyệt và mượn đồ', 'Giảng viên duyệt, sau đó nhóm nhận đồ.', false),
    ];
    final current = steps.indexWhere((s) => !s.$3);

    String? action;
    VoidCallback? onAction;
    String? note;
    if (team == null) {
      action = 'Lập nhóm';
      onAction = () => _setUpTeam(context, ref, cp.classInfo.id);
    } else {
      if (!cp.iAmLeader) {
        note = 'Đang chờ trưởng nhóm tạo đề tài.';
      } else if (!team.isReadyForProject) {
        note = 'Đang chờ các bạn được mời phản hồi.';
      } else {
        action = 'Tạo đề tài';
        onAction = () async {
          await context.push('/teams/${team.id}/project/new');
          _refreshProjects(ref);
        };
      }
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Bắt đầu', style: AppText.headline()),
          const SizedBox(height: 2),
          Text('Ba bước đến đề tài đầu tiên.', style: AppText.footnote()),
          const SizedBox(height: 12),
          for (var i = 0; i < steps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: steps[i].$3
                          ? AppColors.success
                          : i == current
                          ? AppColors.primary
                          : AppColors.fill,
                    ),
                    child: steps[i].$3
                        ? const Icon(CupertinoIcons.checkmark, size: 12, color: Colors.white)
                        : Text(
                            '${i + 1}',
                            style: AppText.footnote(
                              color: i == current ? Colors.white : AppColors.textMuted,
                              weight: FontWeight.w600,
                            ),
                          ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          steps[i].$1,
                          style: AppText.body(color: steps[i].$3 ? AppColors.textMuted : AppColors.label)
                              .copyWith(fontWeight: i == current ? FontWeight.w600 : FontWeight.w400),
                        ),
                        if (i == current) Text(steps[i].$2, style: AppText.footnote()),
                      ],
                    ),
                  ),
                  if (steps[i].$3)
                    Text(
                      'Xong',
                      style: AppText.footnote(color: AppColors.success, weight: FontWeight.w600),
                    ),
                ],
              ),
            ),
          if (note != null)
            Text(
              note,
              style: AppText.footnote(color: AppColors.warning, weight: FontWeight.w500),
            ),
          if (action != null) ...[
            const SizedBox(height: 4),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              onPressed: onAction,
              child: Text(action),
            ),
          ],
        ],
      ),
    );
  }
}
