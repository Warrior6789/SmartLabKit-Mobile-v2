import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';
import '../teams/team_screens.dart';
import 'team_formation_screens.dart';

// First pages of the lecturer queues; [PagedList] loads the rest on scroll. Home uses totalCount + the first rows.
Future<Paged<Json>> _loadPendingProjects(ApiClient api, int page) =>
    api.getPaged('/api/projects/pending-approval', (j) => j, page: page, size: kPageSize);

Future<Paged<Json>> _loadFinalSubmissions(ApiClient api, int page) =>
    api.getPaged('/api/projects/final-submissions', (j) => j, page: page, size: kPageSize);

final pendingProjectsProvider = FutureProvider.autoDispose<Paged<Json>>((ref) {
  return _loadPendingProjects(ref.watch(apiProvider), 1);
});

final finalSubmissionsProvider = FutureProvider.autoDispose<Paged<Json>>((ref) {
  return _loadFinalSubmissions(ref.watch(apiProvider), 1);
});

final lecturerClassesProvider = FutureProvider.autoDispose<List<ClassInfo>>((ref) {
  return ref.watch(apiProvider).getList('/api/classes/my', ClassInfo.new);
});

void _refreshAll(WidgetRef ref) {
  ref.invalidate(pendingProjectsProvider);
  ref.invalidate(finalSubmissionsProvider);
  ref.invalidate(lecturerClassesProvider);
  ref.invalidate(lecturerOverdueProvider);
  ref.invalidate(unreadCountProvider);
}

/// Grey message inside a white block, for an empty section.
Widget _emptySection(String text) => GroupedSection(children: [
      Padding(padding: const EdgeInsets.all(16), child: Text(text, style: AppText.subhead())),
    ]);

class LecturerHomeScreen extends ConsumerWidget {
  const LecturerHomeScreen({super.key, required this.onOpenTab});

  /// Switches the bottom tab: 1 = Classes, 2 = Projects.
  final ValueChanged<int> onOpenTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final pending = ref.watch(pendingProjectsProvider).value;
    final finals = ref.watch(finalSubmissionsProvider).value;
    final classes = ref.watch(lecturerClassesProvider).value;
    final overdue = ref.watch(lecturerOverdueProvider).value?.totalCount;

    /// Opens the Projects tab on [filter] (To approve, Final review...).
    void projects(String filter) {
      ref.read(lecturerProjectFilterProvider.notifier).show(filter);
      onOpenTab(2);
    }

    /// [count] -1 = a link tile without a number.
    Widget stat(String label, int? count, IconData icon, Color color, VoidCallback onTap) => Expanded(
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.md),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      SettingsIcon(icon, color, size: 28),
                      const Spacer(),
                      if (count == -1)
                        const Icon(CupertinoIcons.chevron_forward, color: Color(0xFFC4C4C7))
                      else
                        Text(count == null ? '…' : '$count', style: AppText.largeTitle()),
                    ]),
                    const SizedBox(height: 10),
                    Text(label, style: AppText.subhead()),
                  ],
                ),
              ),
            ),
          ),
        );

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator.adaptive(
          onRefresh: () async => _refreshAll(ref),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 24),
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
                    const SizedBox(height: 16),
                    Row(children: [
                      stat('Đề tài chờ duyệt', pending?.totalCount, CupertinoIcons.doc_text_fill,
                          AppColors.warning, () => projects('To approve')),
                      const SizedBox(width: 12),
                      stat('Nộp cuối kỳ', finals?.totalCount, CupertinoIcons.checkmark_seal_fill,
                          AppColors.success, () => projects('Final review')),
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      stat('Lớp của tôi', classes?.length, CupertinoIcons.book_fill, AppColors.indigo,
                          () => onOpenTab(1)),
                      const SizedBox(width: 12),
                      stat('Đơn quá hạn', overdue, CupertinoIcons.exclamationmark_circle_fill,
                          (overdue ?? 0) > 0 ? AppColors.danger : AppColors.success,
                          () => context.push('/lecturer/overdue')),
                    ]),
                    const SizedBox(height: 12),
                    Row(children: [
                      stat('Theo dõi mượn', -1, CupertinoIcons.arrow_right_arrow_left, AppColors.primary,
                          () => context.push('/lecturer/borrows')),
                      const SizedBox(width: 12),
                      stat('Báo cáo', -1, CupertinoIcons.chart_bar_alt_fill, AppColors.neutral,
                          () => context.push('/lecturer/reports')),
                    ]),
                    SectionCaption(
                      'Đề tài chờ duyệt',
                      trailing: CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: Size.zero,
                        onPressed: () => projects('To approve'),
                        child: Text('Xem tất cả', style: AppText.footnote(color: AppColors.primary)),
                      ),
                    ),
                    if (pending == null)
                      const Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator())
                    else if (pending.items.isEmpty)
                      _emptySection('Không có đề tài chờ duyệt.')
                    else
                      GroupedSection(
                        dividerIndent: 58,
                        children: [for (final p in onePerProject(pending.items).take(5)) PendingProjectRow(p)],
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

/// The pending list has one row per lab request; the lecturer decides a project once, so keep one row per project.
List<Json> onePerProject(List<Json> rows) {
  final seen = <Object?>{};
  return [for (final r in rows) if (seen.add(r['projectId'])) r];
}

/// A project proposal waiting for the lecturer, as a grouped-list row.
class PendingProjectRow extends StatelessWidget {
  const PendingProjectRow(this.p, {super.key});

  final Json p;

  @override
  Widget build(BuildContext context) {
    final supplementary = p['isSupplementary'] as bool;
    final highValue = p['hasHighValue'] == true;
    final room = p['roomCode'] as String?;
    final siblings = p['pendingRequestCount'] as int? ?? 1;
    return GroupedRow(
      leading: SettingsIcon(
        supplementary ? CupertinoIcons.plus_square_fill : CupertinoIcons.doc_text_fill,
        highValue ? AppColors.danger : AppColors.warning,
      ),
      title: p['title'] as String,
      subtitle: [
        if (room != null) siblings > 1 ? '$siblings đơn: ${p['pendingRoomCodes'] ?? ''}' : 'Đơn $room',

        p['teamName'],
        p['classCode'],
        if (siblings <= 1) '${p['componentCount']} linh kiện',
        if (highValue) 'Giá trị cao',
        'Hạn ${formatDate(parseDate(p['dueDate']))}',
      ].whereType<String>().join(' · '),
      trailing: StatusBadge(supplementary ? 'Mượn thêm' : 'Submitted'),
      onTap: () => context.push('/projects/${p['projectId']}'),
    );
  }
}

/// The lecturer's classes, one semester at a time (the current one by default), sorted by class code.
/// Only semesters from the past year get a pill; older ones are grouped under "Cũ hơn".
class LecturerClassesScreen extends ConsumerStatefulWidget {
  const LecturerClassesScreen({super.key});

  @override
  ConsumerState<LecturerClassesScreen> createState() => _LecturerClassesScreenState();
}

class _LecturerClassesScreenState extends ConsumerState<LecturerClassesScreen> {
  /// Pill picked by the lecturer (a semester code, "Tất cả" or "Cũ hơn"); null until they pick.
  String? _picked;

  Widget _section(List<ClassInfo> classes) => GroupedSection(
        dividerIndent: 58,
        children: [
          for (final c in classes)
            ClassCard(c, forLecturer: true, onTap: () => context.push('/lecturer/classes/${c.id}')),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final dates = ref.watch(semesterDatesProvider).value;
    return Scaffold(
      appBar: AppBar(title: const Text('Lớp của tôi'), actions: const [NotificationBell()]),
      body: AsyncBody<List<ClassInfo>>(
        value: ref.watch(lecturerClassesProvider),
        onRefresh: () async {
          ref.invalidate(lecturerClassesProvider);
          ref.invalidate(semesterDatesProvider);
        },
        builder: (all) {
          if (all.isEmpty) {
            return ListView(children: const [
              SizedBox(height: 60),
              EmptyView('Bạn chưa được phân công lớp nào', icon: CupertinoIcons.book),
            ]);
          }
          final classes = [...all]..sort((a, b) => a.classCode.compareTo(b.classCode));
          final view = semesterView(classes, dates, _picked);
          final shownClasses = classesOf(classes, view);
          final list = ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                child: Text('${shownClasses.length} lớp', style: AppText.subhead()),
              ),
              if (view.grouped == null)
                _section(shownClasses)
              else
                for (final s in view.grouped!) ...[
                  SectionCaption('Học kỳ $s'),
                  _section(classes.where((c) => c.semesterCode == s).toList()),
                ],
            ],
          );
          if (view.pills.length < 2) return list;
          return Column(
            children: [
              // Pills like the Components tab: All, each recent semester newest first, then older ones.
              FilterBar(
                labels: view.pills,
                selected: view.shown,
                onSelected: (l) => setState(() => _picked = l),
              ),
              Expanded(child: list),
            ],
          );
        },
      ),
    );
  }
}

/// A class seen by its lecturer: course name and codes, three numbers about the class, then its students.
/// Projects live in the Projects tab.
class LecturerClassDetailScreen extends ConsumerWidget {
  const LecturerClassDetailScreen({super.key, required this.classId});

  final String classId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final classValue = ref.watch(classProvider(classId));
    final roster = ref.watch(classStudentsProvider(classId)).value;
    final studying = roster?.where((s) => s['status'] == 'Studying').toList();
    final teams = studying?.map((s) => s['teamId']).whereType<String>().toSet().length;
    final noTeam = studying?.where((s) => s['teamId'] == null).length;

    return Scaffold(
      appBar: AppBar(title: Text(classValue.value?.classCode ?? 'Lớp')),
      body: AsyncBody<ClassInfo>(
        value: classValue,
        onRefresh: () async {
          ref.invalidate(classProvider(classId));
          ref.invalidate(classStudentsProvider(classId));
          ref.invalidate(classProjectsProvider(classId));
          ref.invalidate(teamFormationProvider(classId));
        },
        builder: (c) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Text(c.courseName, style: AppText.title().copyWith(fontSize: 24)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _Chip(CupertinoIcons.book, c.classCode),
                _Chip(CupertinoIcons.square_stack_3d_up, c.courseCode),
                _Chip(CupertinoIcons.calendar, c.semesterCode),
              ],
            ),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(child: _ClassStat('Sinh viên', '${c.currentStudents}/${c.maxStudents}', AppColors.primary)),
              const SizedBox(width: 10),
              Expanded(child: _ClassStat('Nhóm', teams == null ? '…' : '$teams', AppColors.indigo)),
              const SizedBox(width: 10),
              Expanded(
                child: _ClassStat(
                  'Chưa có nhóm',
                  noTeam == null ? '…' : '$noTeam',
                  (noTeam ?? 0) > 0 ? AppColors.warning : AppColors.success,
                ),
              ),
            ]),
            TeamFormationSection(classId: classId),
            ClassRoster(classId: classId),
          ],
        ),
      ),
    );
  }
}

/// Small grey capsule with an icon, for the codes under a title.
class _Chip extends StatelessWidget {
  const _Chip(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: AppColors.textMuted),
        const SizedBox(width: 5),
        Text(text, style: AppText.footnote(color: AppColors.label, weight: FontWeight.w500)),
      ]),
    );
  }
}

/// White tile: big number, label underneath, a colored dot for meaning.
class _ClassStat extends StatelessWidget {
  const _ClassStat(this.label, this.value, this.color);

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: AppText.title().copyWith(fontSize: 22)),
          const SizedBox(height: 4),
          Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.footnote())),
          ]),
        ],
      ),
    );
  }
}

/// Views of the lecturer Projects tab. The first three are the work waiting for the lecturer
/// (what the old Approvals tab showed); the others browse every project of their classes.
const lecturerProjectFilters = ['All', 'To approve', 'Final review', 'Approved', 'Rejected'];

/// View the Projects tab opens on; Home sets it before switching tab.
class LecturerProjectFilterNotifier extends Notifier<String> {
  @override
  String build() => 'All';

  void show(String filter) => state = filter;
}

final lecturerProjectFilterProvider =
    NotifierProvider<LecturerProjectFilterNotifier, String>(LecturerProjectFilterNotifier.new);

typedef LecturerProjectQuery = ({String filter, String? classId, String search});

/// Projects for every view except Extensions. "To approve" only searches on the server, so its class
/// filter is applied on the client by class code; the other views filter by class on the server.
Future<Paged<Json>> _loadLecturerProjects(ApiClient api, LecturerProjectQuery q, int page) {
  switch (q.filter) {
    case 'To approve':
      return api.getPaged('/api/projects/pending-approval', (j) => j,
          query: {'search': q.search}, page: page, size: kPageSize);
    case 'Final review':
      return api.getPaged('/api/projects/final-submissions', (j) => j,
          query: {'search': q.search, 'classId': q.classId}, page: page, size: kPageSize);
    default:
      final status = switch (q.filter) { 'Approved' => 'Approved', 'Rejected' => 'Rejected', _ => null };
      return api.getPaged('/api/projects', (j) => j,
          query: {'status': status, 'classId': q.classId, 'search': q.search}, page: page, size: kPageSize);
  }
}

final lecturerProjectsProvider = FutureProvider.autoDispose.family<Paged<Json>, LecturerProjectQuery>((ref, q) {
  return _loadLecturerProjects(ref.watch(apiProvider), q, 1);
});

/// Lecturer "Projects" tab: what waits for a decision (proposals, extensions, final submissions) and every
/// project of their classes, with search and a class filter. Also opened as a page filtered on one class.
class LecturerProjectsScreen extends ConsumerStatefulWidget {
  const LecturerProjectsScreen({super.key, this.classId, this.classCode});

  final String? classId;
  final String? classCode;

  @override
  ConsumerState<LecturerProjectsScreen> createState() => _LecturerProjectsScreenState();
}

class _LecturerProjectsScreenState extends ConsumerState<LecturerProjectsScreen> {
  final _searchController = TextEditingController();
  String _search = '';
  late String? _classId = widget.classId;
  String _pageFilter = 'All';

  /// Opened from a class: a page with its own view. As a tab: the view Home can set.
  bool get _page => widget.classId != null;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _setFilter(String f) {
    if (_page) {
      setState(() => _pageFilter = f);
    } else {
      ref.read(lecturerProjectFilterProvider.notifier).show(f);
    }
  }

  Future<void> _pickClass(List<ClassInfo> classes) async {
    final id = await pickOption<String>(
      context,
      title: 'Lớp',
      options: [
        const SheetOption('Tất cả lớp', ''),
        for (final c in classes) SheetOption('${c.classCode} · ${c.courseName}', c.id),
      ],
    );
    if (id != null) setState(() => _classId = id.isEmpty ? null : id);
  }

  @override
  Widget build(BuildContext context) {
    final filter = _page ? _pageFilter : ref.watch(lecturerProjectFilterProvider);
    final classes = ref.watch(lecturerClassesProvider).value ?? [];
    final cls = classes.where((c) => c.id == _classId).firstOrNull;
    // Queues return classCode only, so the class filter matches on the code there.
    final selectedCode = _classId == null ? null : (cls?.classCode ?? widget.classCode);

    // Waiting counts shown in the filter labels, e.g. "To approve (2)".
    final waiting = {
      'To approve': ref.watch(pendingProjectsProvider).value?.totalCount ?? 0,
      'Final review': ref.watch(finalSubmissionsProvider).value?.totalCount ?? 0,
    };
    String label(String f) => (waiting[f] ?? 0) > 0 ? '$f (${waiting[f]})' : f;
    final labels = [for (final f in lecturerProjectFilters) label(f)];

    final header = Padding(
      padding: EdgeInsets.fromLTRB(16, _page ? 4 : MediaQuery.paddingOf(context).top + 8, _page ? 16 : 4, 0),
      child: Row(children: [
        Expanded(
          child: CupertinoSearchTextField(
            controller: _searchController,
            placeholder: 'Đề tài hoặc nhóm',
            style: AppText.body(),
            onSubmitted: (v) => setState(() => _search = v.trim()),
            onSuffixTap: () {
              _searchController.clear();
              setState(() => _search = '');
            },
          ),
        ),
        if (!_page) ...[
          IconButton(
            tooltip: 'Lớp',
            onPressed: classes.isEmpty ? null : () => _pickClass(classes),
            icon: Icon(
              _classId == null
                  ? CupertinoIcons.line_horizontal_3_decrease_circle
                  : CupertinoIcons.line_horizontal_3_decrease_circle_fill,
            ),
          ),
          const NotificationBell(),
        ],
      ]),
    );

    return Scaffold(
      appBar: _page ? AppBar(title: Text(widget.classCode == null ? 'Đề tài' : 'Đề tài ${widget.classCode}')) : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          FilterBar(
            labels: labels,
            selected: label(filter),
            onSelected: (l) => _setFilter(lecturerProjectFilters[labels.indexOf(l)]),
          ),
          if (!_page && cls != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Row(children: [
                Text('Lớp: ${cls.classCode}', style: AppText.footnote(color: AppColors.primary)),
                CupertinoButton(
                  padding: const EdgeInsets.only(left: 6),
                  minimumSize: Size.zero,
                  onPressed: () => setState(() => _classId = null),
                  child: const Icon(CupertinoIcons.xmark_circle_fill, size: 16, color: Color(0xFFC7C7CC)),
                ),
              ]),
            ),
          Expanded(child: _projects(filter, selectedCode)),
        ],
      ),
    );
  }

  Widget _projects(String filter, String? selectedCode) {
    final q = (filter: filter, classId: _classId, search: _search);
    final queue = filter == 'To approve' || filter == 'Final review';
    return AsyncBody<Paged<Json>>(
      value: ref.watch(lecturerProjectsProvider(q)),
      onRefresh: () async {
        ref.invalidate(lecturerProjectsProvider(q));
        ref.invalidate(pendingProjectsProvider);
        ref.invalidate(finalSubmissionsProvider);
      },
      builder: (page) => page.items.isEmpty
          ? ListView(children: [
              const SizedBox(height: 60),
              EmptyView(
                switch (filter) {
                  'To approve' => 'Không có đề tài chờ duyệt.',
                  'Final review' => 'Không có bài cuối chờ chấm.',
                  _ => 'Chưa có đề tài.',
                },
                icon: queue ? CupertinoIcons.checkmark_seal : CupertinoIcons.folder,
              ),
            ])
          : PagedList<Json>(
              firstPage: page,
              loadPage: (p) => _loadLecturerProjects(ref.read(apiProvider), q, p),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              header: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    '${page.totalCount} ${queue ? 'đang chờ' : 'đề tài'}',
                    style: AppText.footnote(),
                  ),
                ),
              ],
              build: (items) {
                final shown = filter == 'To approve' && selectedCode != null
                    ? items.where((p) => p['classCode'] == selectedCode).toList()
                    : items;
                return [
                  GroupedSection(
                    dividerIndent: 58,
                    children: [
                      for (final p in filter == 'To approve' ? onePerProject(shown) : shown)
                        if (filter == 'To approve')
                          PendingProjectRow(p)
                        else
                          _ProjectRow(p, finalView: filter == 'Final review'),
                    ],
                  ),
                ];
              },
            ),
    );
  }

}

class _ProjectRow extends StatelessWidget {
  const _ProjectRow(this.p, {required this.finalView});

  final Json p;
  final bool finalView;

  @override
  Widget build(BuildContext context) {
    final status = p['status'] as String? ?? 'Approved';
    final finalStatus = p['finalStatus'] as String?;
    return GroupedRow(
      leading: SettingsIcon(
        finalView ? CupertinoIcons.checkmark_seal_fill : CupertinoIcons.folder_fill,
        finalView ? AppColors.success : StatusBadge.colorOf(status),
      ),
      title: p['title'] as String,
      subtitle: [
        p['teamName'],
        p['classCode'],
        if (finalView)
          'Gửi lúc ${formatDateTime(parseDate(p['finalSubmittedAt']))}'
        else ...[
          if (p['componentCount'] != null) '${p['componentCount']} linh kiện',
          if (finalStatus != null) viLabel('Final $finalStatus'),
        ],
      ].whereType<String>().join(' · '),
      trailing: StatusBadge(finalView ? 'Pending' : status),
      onTap: () => context.push('/projects/${p['projectId']}'),
    );
  }
}

/// Students of a class with their team (`GET /api/classes/{id}/students`: the class lecturer or an admin).
final classStudentsProvider = FutureProvider.autoDispose.family<List<Json>, String>((ref, classId) {
  return ref.watch(apiProvider).getList('/api/classes/$classId/students', (j) => j);
});

/// "Students" section of a class page: count, students without a team, search, and either one row per team
/// (tap to see its members) or one row per student. Tapping a student opens their team or emails them.
class ClassRoster extends ConsumerStatefulWidget {
  const ClassRoster({super.key, required this.classId});

  final String classId;

  @override
  ConsumerState<ClassRoster> createState() => _ClassRosterState();
}

class _ClassRosterState extends ConsumerState<ClassRoster> {
  String _search = '';
  bool _byTeam = true;

  Future<void> _actions(Json s) async {
    final action = await pickOption<String>(
      context,
      title: '${s['fullName']}',
      message: '${s['studentCode']} · ${s['email']}',
      options: [
        if (s['teamId'] != null) SheetOption('Mở nhóm ${s['teamName']}', 'team'),
        const SheetOption('Gửi email', 'mail'),
      ],
    );
    if (!mounted || action == null) return;
    if (action == 'team') {
      context.push('/teams/${s['teamId']}');
      return;
    }
    final ok = await launchUrl(Uri(scheme: 'mailto', path: s['email'] as String));
    if (!ok && mounted) showMessage(context, 'Không mở được ứng dụng email', error: true);
  }

  Widget _studentRow(Json s) => GroupedRow(
        leading: Opacity(
          opacity: s['status'] == 'Studying' ? 1 : 0.4,
          child: Avatar(name: s['fullName'] as String, url: s['avatarUrl'] as String?, radius: 18),
        ),
        title: s['fullName'] as String,
        subtitle: [
          s['studentCode'],
          if (s['teamName'] != null) '${s['teamName']}${s['isTeamLeader'] == true ? ' (trưởng nhóm)' : ''}',
        ].join(' · '),
        trailing: s['status'] != 'Studying'
            ? StatusBadge(s['status'] as String)
            : s['teamId'] == null
                ? const StatusBadge('No team')
                : null,
        onTap: () => _actions(s),
      );

  /// One row per team, by name, with its member count and project; tapping it opens the team, where its
  /// members are listed. A search for a student keeps that student's team. Students without a team come last.
  List<Widget> _teamBlocks(List<Json> all, List<Json> shown) {
    final projects = ref.watch(classProjectsProvider(widget.classId)).value ?? const <Project>[];
    final teamIds = <String, String>{
      for (final s in all)
        if (s['teamId'] != null) s['teamId'] as String: s['teamName'] as String? ?? 'Nhóm',
    };
    final order = teamIds.keys.where((id) => shown.any((s) => s['teamId'] == id)).toList()
      ..sort((a, b) => teamIds[a]!.toLowerCase().compareTo(teamIds[b]!.toLowerCase()));
    final blocks = <Widget>[];
    if (order.isNotEmpty) {
      blocks.add(GroupedSection(
        dividerIndent: 64,
        children: [
          for (final id in order)
            Builder(builder: (context) {
              final count = all.where((s) => s['teamId'] == id).length;
              final project = projects.where((p) => p.teamId == id).firstOrNull;
              return GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.person_3_fill, AppColors.indigo),
                title: teamIds[id]!,
                subtitle: [
                  '$count thành viên',
                  project == null ? 'Chưa có đề tài' : project.title,
                ].join(' · '),
                trailing: project == null ? null : StatusBadge(project.status),
                onTap: () => context.push('/teams/$id'),
              );
            }),
        ],
      ));
    }
    final loners = shown.where((s) => s['teamId'] == null).toList();
    if (loners.isNotEmpty) {
      blocks.add(SectionCaption('Chưa có nhóm (${loners.length})'));
      blocks.add(GroupedSection(dividerIndent: 64, children: [for (final s in loners) _studentRow(s)]));
    }
    return blocks;
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(classStudentsProvider(widget.classId));
    return value.when(
      skipLoadingOnReload: true,
      loading: () => const Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator()),
      error: (e, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionCaption('Sinh viên'),
        GroupedSection(children: [
          Padding(padding: const EdgeInsets.all(16), child: Text('$e', style: AppText.subhead(color: AppColors.danger))),
        ]),
      ]),
      data: (all) {
        final studying = all.where((s) => s['status'] == 'Studying').toList();
        final noTeam = studying.where((s) => s['teamId'] == null).length;
        final q = _search.toLowerCase();
        final shown = q.isEmpty
            ? all
            : all
                .where((s) =>
                    (s['fullName'] as String).toLowerCase().contains(q) ||
                    (s['studentCode'] as String).toLowerCase().contains(q) ||
                    ((s['teamName'] as String?) ?? '').toLowerCase().contains(q))
                .toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionCaption(
              'Sinh viên (${studying.length})',
              trailing: noTeam > 0 ? Text('$noTeam chưa có nhóm', style: AppText.footnote(color: AppColors.warning)) : null,
            ),
            if (all.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CupertinoSlidingSegmentedControl<bool>(
                  groupValue: _byTeam,
                  children: const {
                    true: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Theo nhóm')),
                    false: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Danh sách')),
                  },
                  onValueChanged: (v) => setState(() => _byTeam = v ?? true),
                ),
              ),
            if (all.length > 8)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: CupertinoSearchTextField(
                  placeholder: 'Tên, mã sinh viên hoặc nhóm',
                  style: AppText.body(),
                  onChanged: (v) => setState(() => _search = v.trim()),
                ),
              ),
            if (all.isEmpty)
              GroupedSection(children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('Chưa có sinh viên.', style: AppText.subhead()),
                ),
              ])
            else if (_byTeam)
              ..._teamBlocks(all, shown)
            else
              GroupedSection(dividerIndent: 64, children: [for (final s in shown) _studentRow(s)]),
          ],
        );
      },
    );
  }
}

// ───────────────────────────── Overdue loans ─────────────────────────────

/// Overdue loans of the lecturer's classes (`GET /api/reports/borrowing/overdue`, scoped by the server).
Future<Paged<Json>> _loadOverdue(ApiClient api, int page) =>
    api.getPaged('/api/reports/borrowing/overdue', (j) => j, page: page, size: kPageSize);

final lecturerOverdueProvider = FutureProvider.autoDispose<Paged<Json>>((ref) {
  return _loadOverdue(ref.watch(apiProvider), 1);
});

/// Students of my classes who are late returning lab components, longest overdue first.
class OverdueLoansScreen extends ConsumerWidget {
  const OverdueLoansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Đơn quá hạn')),
      body: AsyncBody<Paged<Json>>(
        value: ref.watch(lecturerOverdueProvider),
        onRefresh: () async => ref.invalidate(lecturerOverdueProvider),
        builder: (page) => page.items.isEmpty
            ? ListView(children: const [
                SizedBox(height: 60),
                EmptyView('Không ai trong lớp của bạn trả linh kiện trễ.',
                    icon: CupertinoIcons.checkmark_seal),
              ])
            : PagedList<Json>(
                firstPage: page,
                loadPage: (p) => _loadOverdue(ref.read(apiProvider), p),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                header: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Text('${page.totalCount} đơn quá hạn',
                        style: AppText.footnote()),
                  ),
                ],
                build: (items) => [
                  for (var i = 0; i < items.length; i++) ...[
                    if (i > 0) const SizedBox(height: 12),
                    _OverdueCard(items[i]),
                  ],
                ],
              ),
      ),
    );
  }
}

class _OverdueCard extends StatelessWidget {
  const _OverdueCard(this.o);

  final Json o;

  @override
  Widget build(BuildContext context) {
    final days = o['daysOverdue'] as int? ?? 0;
    final items = parseList(o['outstandingItems'], (j) => j);
    return GroupedSection(
      children: [
        GroupedRow(
          leading: Avatar(name: o['requesterName'] as String, radius: 18),
          title: o['requesterName'] as String,
          subtitle: ['#${o['requestCode']}', o['classCode'], o['projectTitle']].whereType<String>().join(' · '),
          trailing: StatusBadge('Trễ $days ngày'),
          onTap: () => context.push('/borrow/${o['borrowRequestId']}'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Hạn ${formatDate(parseDate(o['dueDate']))} · trả tại ${o['roomCode']}',
                style: AppText.subhead(color: AppColors.danger),
              ),
              const SizedBox(height: 6),
              for (final it in items)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '• ${it['componentName']}'
                    '${it['itemCode'] != null ? ' (${it['itemCode']})' : ''} × ${it['quantity']}',
                    style: AppText.body(),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

// ───────────────────────────── Borrow tracking ─────────────────────────────

/// Borrow requests of the lecturer's classes (`GET /api/borrow-requests/teaching`), up to 300, to follow them.
final teachingBorrowsProvider = FutureProvider.autoDispose<List<Json>>((ref) async {
  final api = ref.watch(apiProvider);
  final items = <Json>[];
  var page = 1;
  while (page <= 3) {
    final batch = await api.getPaged('/api/borrow-requests/teaching', (j) => j, page: page, size: 100);
    items.addAll(batch.items);
    if (!batch.hasNext) break;
    page++;
  }
  return items;
});

/// Where a request stands for the lecturer: step key used to filter, label and colour.
({String key, String label, Color color}) borrowProgress(Json r) {
  final status = r['status'] as String? ?? '';
  final due = parseDate(r['dueDate']);
  final borrowed = status == 'Borrowing' || status == 'Overdue';
  if (borrowed && due != null && due.isBefore(DateTime.now())) {
    final days = DateTime.now().difference(due).inDays;
    return (key: 'Quá hạn', label: 'Quá hạn ${days < 1 ? 1 : days} ngày', color: AppColors.danger);
  }
  switch (status) {
    case 'Approved':
      return (key: 'Lab chuẩn bị', label: 'Lab đang chuẩn bị', color: AppColors.warning);
    case 'Ready':
      return (key: 'Chờ nhận', label: 'Chờ nhận linh kiện', color: AppColors.indigo);
    case 'Borrowing':
      return (key: 'Đang mượn', label: 'Đang mượn · hạn ${formatDate(due)}', color: AppColors.primary);
    case 'Returned':
      return (key: 'Đã trả', label: 'Đã trả', color: AppColors.success);
    default:
      return (key: '', label: viLabel(status), color: AppColors.neutral);
  }
}

/// Lecturer follows how each team of their classes borrows: preparing, waiting to pick up, borrowing, overdue, returned.
class TeachingBorrowsScreen extends ConsumerStatefulWidget {
  const TeachingBorrowsScreen({super.key});

  @override
  ConsumerState<TeachingBorrowsScreen> createState() => _TeachingBorrowsScreenState();
}

class _TeachingBorrowsScreenState extends ConsumerState<TeachingBorrowsScreen> {
  static const _steps = ['Lab chuẩn bị', 'Chờ nhận', 'Đang mượn', 'Quá hạn', 'Đã trả'];
  String _step = 'Tất cả';
  String _classCode = '';

  Future<void> _pickClass(List<String> codes) async {
    final picked = await pickOption<String>(
      context,
      title: 'Lớp',
      options: [
        const SheetOption('Tất cả lớp', ''),
        for (final code in codes) SheetOption(code, code),
      ],
    );
    if (picked != null) setState(() => _classCode = picked);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Theo dõi mượn')),
      body: AsyncBody<List<Json>>(
        value: ref.watch(teachingBorrowsProvider),
        onRefresh: () async => ref.invalidate(teachingBorrowsProvider),
        builder: (all) {
          final rows = all
              .map((r) => (request: r, progress: borrowProgress(r)))
              .where((row) => row.progress.key.isNotEmpty)
              .toList();
          final codes = {for (final row in rows) ?row.request['classCode'] as String?}.toList()..sort();
          final inClass = rows.where((row) => _classCode.isEmpty || row.request['classCode'] == _classCode).toList();
          int count(String step) => inClass.where((row) => row.progress.key == step).length;
          final shown = inClass.where((row) => _step == 'Tất cả' || row.progress.key == _step).toList()
            ..sort((a, b) {
              final aLate = a.progress.key == 'Quá hạn';
              final bLate = b.progress.key == 'Quá hạn';
              if (aLate != bLate) return aLate ? -1 : 1;
              final aDue = parseDate(a.request['dueDate']) ?? DateTime(2100);
              final bDue = parseDate(b.request['dueDate']) ?? DateTime(2100);
              return aDue.compareTo(bDue);
            });
          final labels = ['Tất cả (${inClass.length})', for (final s in _steps) '$s (${count(s)})'];
          String labelOf(String step) => labels.firstWhere((l) => l.startsWith('$step ('));

          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              FilterBar(
                labels: labels,
                selected: labelOf(_step),
                onSelected: (label) => setState(() => _step = label.substring(0, label.lastIndexOf(' ('))),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: GroupedSection(
                  children: [
                    GroupedRow(
                      title: 'Lớp',
                      trailing: Text(_classCode.isEmpty ? 'Tất cả lớp' : _classCode, style: AppText.subhead()),
                      onTap: () => _pickClass(codes),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (shown.isEmpty)
                const EmptyView('Không có đơn mượn nào.', icon: CupertinoIcons.tray)
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: GroupedSection(
                    children: [
                      for (final row in shown)
                        GroupedRow(
                          title: row.request['teamName'] as String? ?? row.request['requesterName'] as String? ?? '',
                          subtitle: [row.request['requestCode'], row.request['classCode'], row.request['projectTitle']]
                              .whereType<String>()
                              .join(' · '),
                          trailing: Text(row.progress.label,
                              style: AppText.footnote(color: row.progress.color).copyWith(fontWeight: FontWeight.w600)),
                          onTap: () => context.push('/borrow/${row.request['borrowRequestId']}'),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
