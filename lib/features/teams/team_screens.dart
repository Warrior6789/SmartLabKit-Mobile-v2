import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';
import '../projects/project_screens.dart';

final myClassesProvider = FutureProvider.autoDispose<List<ClassInfo>>((ref) {
  return ref.watch(apiProvider).getList('/api/classes/my', ClassInfo.new);
});

final classProvider = FutureProvider.autoDispose.family<ClassInfo, String>((ref, id) async {
  return ClassInfo(await ref.watch(apiProvider).get('/api/classes/$id') as Json);
});

/// The student's team in a class, or null when they have none yet (API answers 404).
final myTeamProvider = FutureProvider.autoDispose.family<Team?, String>((ref, classId) async {
  try {
    return Team(await ref.watch(apiProvider).get('/api/classes/$classId/team') as Json);
  } on ApiException catch (e) {
    if (e.statusCode == 404) return null;
    rethrow;
  }
});

final teamProvider = FutureProvider.autoDispose.family<Team, String>((ref, id) async {
  return Team(await ref.watch(apiProvider).get('/api/teams/$id') as Json);
});

final classProjectsProvider = FutureProvider.autoDispose.family<List<Project>, String>((ref, classId) async {
  final page = await ref
      .watch(apiProvider)
      .getPaged('/api/projects', Project.new, query: {'classId': classId}, size: 50);
  return page.items;
});

/// Team rules of a class seen by a student: team count and the most teams students may create.
final teamFormationProvider = FutureProvider.autoDispose.family<Json, String>((ref, classId) async {
  return await ref.watch(apiProvider).get('/api/classes/$classId/team-formation') as Json;
});

final invitationsProvider = FutureProvider.autoDispose<List<TeamInvitation>>((ref) {
  return ref.watch(apiProvider).getList('/api/team-invitations/me', TeamInvitation.new);
});

/// Semesters by how they stand today, from their dates (`isActive` is left on for old and future ones too):
/// [current] contains today, [started] has begun, [newestFirst] lists every code by start date, latest first,
/// [starts] gives each code's start date. Used to open the class lists on the current semester and order them.
typedef SemesterDates = ({
  Set<String> current,
  Set<String> started,
  List<String> newestFirst,
  Map<String, DateTime> starts,
});

final semesterDatesProvider = FutureProvider.autoDispose<SemesterDates>((ref) async {
  final semesters = await ref.watch(apiProvider).getList('/api/semesters', (j) => j);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final current = <String>{};
  final started = <String>{};
  final starts = <String, DateTime>{};
  for (final s in semesters) {
    final code = s['semesterCode'] as String;
    final start = DateTime.tryParse(s['startDate'] as String? ?? '');
    final end = DateTime.tryParse(s['endDate'] as String? ?? '');
    if (start != null) starts[code] = start;
    if (start == null || start.isAfter(today)) continue;
    started.add(code);
    if (end != null && !end.isBefore(today)) current.add(code);
  }
  final newestFirst = starts.keys.toList()..sort((a, b) => starts[b]!.compareTo(starts[a]!));
  return (current: current, started: started, newestFirst: newestFirst, starts: starts);
});

const kAllSemestersPill = 'Tất cả';
const kOlderSemestersPill = 'Cũ hơn';

/// How a class list is split by semester: [pills] for the [FilterBar], the [shown] pill, and when [shown] is
/// "All" or "Older", the semesters to list under their own heading ([grouped], newest first; null for one semester).
typedef SemesterView = ({List<String> pills, String shown, List<String>? grouped});

/// Only semesters that started within the past year (or have not started, or have no known start) get a pill,
/// newest first; older ones share "Cũ hơn". Opens on [picked], else the newest recent semester running today,
/// else the newest that has begun, else the newest.
SemesterView semesterView(List<ClassInfo> classes, SemesterDates? dates, String? picked) {
  final codes = classes.map((c) => c.semesterCode).toSet().toList();
  if (dates != null) {
    int rank(String s) {
      final i = dates.newestFirst.indexOf(s);
      return i < 0 ? dates.newestFirst.length : i;
    }
    codes.sort((a, b) => rank(a).compareTo(rank(b)));
  }
  final now = DateTime.now();
  final yearAgo = DateTime(now.year - 1, now.month, now.day);
  bool isRecent(String s) {
    final start = dates?.starts[s];
    return start == null || !start.isBefore(yearAgo);
  }
  final recent = codes.where(isRecent).toList();
  final older = codes.where((s) => !isRecent(s)).toList();
  final pills = [
    if (recent.length > 1) kAllSemestersPill,
    ...recent,
    if (older.isNotEmpty) kOlderSemestersPill,
  ];
  final String shown;
  if (picked != null && pills.contains(picked)) {
    shown = picked;
  } else if (recent.isEmpty) {
    shown = older.isEmpty ? kAllSemestersPill : kOlderSemestersPill;
  } else if (dates == null) {
    shown = recent.first;
  } else {
    shown = recent.firstWhere(
      dates.current.contains,
      orElse: () => recent.firstWhere(dates.started.contains, orElse: () => recent.first),
    );
  }
  final grouped = switch (shown) {
    kAllSemestersPill => recent,
    kOlderSemestersPill => older,
    _ => null,
  };
  return (pills: pills, shown: shown, grouped: grouped);
}

/// The classes of [view]: one semester, or every semester it groups.
List<ClassInfo> classesOf(List<ClassInfo> classes, SemesterView view) => view.grouped == null
    ? classes.where((c) => c.semesterCode == view.shown).toList()
    : classes.where((c) => view.grouped!.contains(c.semesterCode)).toList();

/// Student "Project" tab: one card per class showing the team's project directly, one semester at a time.
class StudentClassesScreen extends ConsumerStatefulWidget {
  const StudentClassesScreen({super.key});

  @override
  ConsumerState<StudentClassesScreen> createState() => _StudentClassesScreenState();
}

class _StudentClassesScreenState extends ConsumerState<StudentClassesScreen> {
  /// Pill picked by the student (a semester code, "Tất cả" or "Cũ hơn"); null until they pick.
  String? _picked;

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(myClassesProvider);
    final dates = ref.watch(semesterDatesProvider).value;
    final invitations = ref.watch(invitationsProvider).value ?? [];
    final pending = invitations.where((i) => i.status == 'Pending').length;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: AsyncBody<List<ClassInfo>>(
          value: value,
          onRefresh: () async {
            ref.invalidate(myClassesProvider);
            ref.invalidate(invitationsProvider);
            ref.invalidate(myTeamProvider);
            ref.invalidate(classProjectsProvider);
            ref.invalidate(semesterDatesProvider);
          },
          builder: (classes) {
            final view = semesterView(classes, dates, _picked);
            final shownClasses = classesOf(classes, view);
            final header = Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(classes.isEmpty ? 'Chưa có lớp' : '${shownClasses.length} lớp',
                        style: AppText.subhead()),
                  ),
                  IconButton(
                    tooltip: 'Lời mời',
                    onPressed: () => context.push('/team-invitations'),
                    icon: Badge(
                      isLabelVisible: pending > 0,
                      label: Text('$pending'),
                      child: const Icon(CupertinoIcons.envelope),
                    ),
                  ),
                  const NotificationBell(),
                ],
              ),
            );
            final list = ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                if (classes.isEmpty) ...[
                  const SizedBox(height: 60),
                  const EmptyView('Bạn chưa thuộc lớp nào.', icon: CupertinoIcons.book),
                ] else if (view.grouped == null)
                  for (final c in shownClasses) ...[const SizedBox(height: 12), _ClassProjectCard(c)]
                else
                  for (final s in view.grouped!) ...[
                    SectionCaption('Học kỳ $s'),
                    for (final c in classes.where((c) => c.semesterCode == s)) ...[
                      _ClassProjectCard(c),
                      const SizedBox(height: 12),
                    ],
                  ],
              ],
            );
            return Column(
              children: [
                header,
                // Pills like the Components tab: All, each recent semester newest first, then older ones.
                if (view.pills.length > 1)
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
      ),
    );
  }
}

/// A class as seen from the Project tab: the team's project front and centre, class info as a caption.
class _ClassProjectCard extends ConsumerWidget {
  const _ClassProjectCard(this.c);

  final ClassInfo c;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final team = ref.watch(myTeamProvider(c.id));
    final projects = ref.watch(classProjectsProvider(c.id));
    final t = team.value;
    final project = t == null ? null : (projects.value ?? []).where((p) => p.teamId == t.id).firstOrNull;
    final loading = team.isLoading || (t != null && projects.isLoading);

    final String title;
    final String hint;
    if (loading) {
      title = '…';
      hint = '';
    } else if (project != null) {
      title = project.title;
      hint = [
        t!.teamName,
        '${project.componentCount} linh kiện',
        if (project.finalStatus != null) viLabel('Final ${project.finalStatus}'),
      ].join(' · ');
    } else if (t != null) {
      title = 'Chưa có đề tài';
      hint = '${t.teamName} · bấm để tạo đề tài';
    } else {
      title = 'Chưa có nhóm';
      hint = 'Bấm để tạo nhóm hoặc chấp nhận lời mời';
    }

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await context.push(project != null ? '/projects/${project.id}' : '/classes/${c.id}');
          ref.invalidate(myTeamProvider(c.id));
          ref.invalidate(classProjectsProvider(c.id));
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              SettingsIcon(
                project != null ? CupertinoIcons.folder_fill : CupertinoIcons.person_3_fill,
                project != null ? AppColors.primary : AppColors.indigo,
                size: 40,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${c.classCode} · ${c.courseName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.footnote(),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.headline().copyWith(fontSize: 17),
                    ),
                    if (hint.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.subhead()),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (project != null)
                StatusBadge(project.status)
              else
                const Icon(CupertinoIcons.chevron_right, size: 16, color: Color(0xFFC7C7CC)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A class as a grouped-list row; rounded so it also works standing alone.
class ClassCard extends StatelessWidget {
  const ClassCard(this.c, {super.key, required this.onTap, this.forLecturer = false});

  final ClassInfo c;
  final VoidCallback onTap;

  /// The lecturer's own list: their name is implied, so show the head count instead.
  final bool forLecturer;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: GroupedRow(
        leading: const SettingsIcon(CupertinoIcons.book_fill, AppColors.indigo),
        title: c.courseName,
        subtitle: forLecturer
            ? '${c.classCode} · ${c.currentStudents}/${c.maxStudents} sinh viên'
            : [c.classCode, ?c.instructorName].join(' · '),
        onTap: onTap,
      ),
    );
  }
}

/// A class seen by a student: class info, their team and the team's project.
class StudentClassDetailScreen extends ConsumerWidget {
  const StudentClassDetailScreen({super.key, required this.classId});

  final String classId;

  void _refresh(WidgetRef ref) {
    ref.invalidate(classProvider(classId));
    ref.invalidate(myTeamProvider(classId));
    ref.invalidate(classProjectsProvider(classId));
    ref.invalidate(teamFormationProvider(classId));
  }

  Future<void> _createTeam(BuildContext context, WidgetRef ref) async {
    await context.push('/classes/$classId/team/new');
    _refresh(ref);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final classValue = ref.watch(classProvider(classId));
    final teamValue = ref.watch(myTeamProvider(classId));
    final pending = (ref.watch(invitationsProvider).value ?? []).where((i) => i.status == 'Pending').length;
    final formation = ref.watch(teamFormationProvider(classId)).value;
    final maxTeams = formation?['maxTeamCount'] as int?;
    final classHasAllTeams = maxTeams != null && (formation?['teamCount'] as int? ?? 0) >= maxTeams;
    return Scaffold(
      appBar: AppBar(title: Text(classValue.value?.classCode ?? 'Lớp')),
      body: AsyncBody<ClassInfo>(
        value: classValue,
        onRefresh: () async => _refresh(ref),
        builder: (c) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            Text(c.courseName, style: AppText.title().copyWith(fontSize: 24)),
            Text('${c.classCode} · ${c.courseCode}', style: AppText.subhead()),
            const SectionCaption('Lớp'),
            GroupedSection(
              children: [
                ValueRow('Học kỳ', c.semesterCode),
                ValueRow('Giảng viên', c.instructorName ?? '—'),
                ValueRow('Sinh viên', '${c.currentStudents} / ${c.maxStudents}'),
              ],
            ),
            teamValue.when(
              // Keep showing the current data while a realtime change reloads it in the background.
              skipLoadingOnReload: true,
              loading: () => const Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator()),
              error: (e, _) => ErrorView(e),
              data: (team) {
                if (team == null) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SectionCaption('Nhóm'),
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Icon(CupertinoIcons.person_3_fill, size: 40, color: Color(0xFFC7C7CC)),
                            const SizedBox(height: 8),
                            Text(
                              classHasAllTeams
                                  ? 'Lớp đã đủ $maxTeams nhóm nên không tạo thêm được. Hãy nhận lời mời vào một nhóm, hoặc chờ giảng viên xếp nhóm.'
                                  : 'Bạn chưa có nhóm. Hãy tạo nhóm và mời bạn, hoặc vào nhóm đã mời bạn.',
                              textAlign: TextAlign.center,
                              style: AppText.subhead(),
                            ),
                            const SizedBox(height: 14),
                            if (!classHasAllTeams)
                              FilledButton(
                                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                                onPressed: () => _createTeam(context, ref),
                                child: const Text('Tạo nhóm'),
                              ),
                            CupertinoButton(
                              onPressed: () async {
                                await context.push('/team-invitations');
                                _refresh(ref);
                              },
                              child: Text(
                                pending > 0 ? 'Xem lời mời ($pending)' : 'Xem lời mời',
                                style: AppText.body(color: AppColors.primary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                }
                return _TeamAndProject(classId: classId, team: team, onChanged: () => _refresh(ref));
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _TeamAndProject extends ConsumerWidget {
  const _TeamAndProject({required this.classId, required this.team, required this.onChanged});

  final String classId;
  final Team team;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final me = team.memberByCode(user.studentCode);
    final iAmLeader = me != null && me.studentProfileId == team.leaderId;
    final projects = ref.watch(classProjectsProvider(classId)).value ?? [];
    final project = projects.where((p) => p.teamId == team.id).firstOrNull;
    final members = team.members.where((m) => m.status == 'Accepted').length;
    final invited = team.members.where((m) => m.status == 'Pending').length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionCaption('Nhóm'),
        GroupedSection(
          children: [
            GroupedRow(
              leading: _TeamAvatar(team.teamName, size: 36),
              title: team.teamName,
              subtitle: [
                '$members thành viên',
                if (invited > 0) 'Đã mời $invited',
                if (iAmLeader) 'Bạn là trưởng nhóm',
                if (me != null && team.pendingLeaderId == me.studentProfileId) 'Bạn được đề nghị làm trưởng nhóm',
              ].join(' · '),
              onTap: () async {
                await context.push('/teams/${team.id}');
                onChanged();
              },
            ),
          ],
        ),
        _TeamSteps(classId: classId, project: project),
        const SectionCaption('Đề tài'),
        if (project != null)
          GroupedSection(
            children: [
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.folder_fill, AppColors.primary),
                title: project.title,
                subtitle: [
                  '${project.componentCount} linh kiện',
                  if (project.finalStatus != null) viLabel('Final ${project.finalStatus}'),
                ].join(' · '),
                trailing: StatusBadge(project.status),
                onTap: () async {
                  await context.push('/projects/${project.id}');
                  onChanged();
                },
              ),
            ],
          )
        else if (iAmLeader) ...[
          FilledButton(
            onPressed: team.isReadyForProject
                ? () async {
                    await context.push('/teams/${team.id}/project/new');
                    onChanged();
                  }
                : null,
            child: const Text('Tạo đề tài'),
          ),
          if (!team.isReadyForProject && invited > 0)
            SectionFooter('Còn $invited lời mời chờ phản hồi. Hủy lời mời hoặc chờ các bạn trả lời rồi mới tạo đề tài.'),
          if (!team.isReadyForProject && invited == 0)
            const SectionFooter('Nhóm chưa đủ số thành viên tối thiểu để tạo đề tài.'),
        ] else
          GroupedSection(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Trưởng nhóm chưa tạo đề tài.', style: AppText.subhead()),
              ),
            ],
          ),
      ],
    );
  }
}

/// Where the team is, like the web team card: team → project → lecturer approval → pickup → final submission.
/// Done steps get a green tick; the current one is highlighted with a one-line hint.
class _TeamSteps extends ConsumerWidget {
  const _TeamSteps({required this.classId, required this.project});

  final String classId;
  final Project? project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final formation = ref.watch(teamFormationProvider(classId)).value;
    final choosingOpen = formation?['studentsCanChangeTeams'] == true;
    final p = project == null ? null : (ref.watch(projectDetailProvider(project!.id)).value ?? project);
    final status = p?.status ?? '';
    final finalStatus = p?.finalStatus ?? '';
    final live = (p?.borrowRequests ?? const <BorrowSummary>[])
        .where((b) => b.status != 'Cancelled' && b.status != 'Rejected')
        .toList();
    const receivedStatuses = {'Borrowing', 'Overdue', 'Returned'};
    const labAcceptedStatuses = {'Ready', 'Borrowing', 'Overdue', 'Returned'};
    final someLabAccepted = live.any((b) => labAcceptedStatuses.contains(b.status));
    final allLabAccepted = live.isNotEmpty && live.every((b) => labAcceptedStatuses.contains(b.status));
    final received = live.any((b) => receivedStatuses.contains(b.status));
    final approved = status == 'Approved';

    var projectHint = 'Trưởng nhóm tạo đề tài và chọn linh kiện.';
    if (status == 'Draft') projectHint = 'Đề tài đang nháp, trưởng nhóm gửi duyệt khi xong.';
    if (status == 'Rejected') projectHint = 'Giảng viên trả lại đề tài, sửa rồi gửi duyệt lại.';
    final labAcceptHint = someLabAccepted
        ? 'Một số lab đã hẹn ngày, đang chờ các lab còn lại xác nhận.'
        : 'Chờ nhân viên lab kiểm tra kho và hẹn ngày nhận linh kiện.';
    const borrowHint = 'Lab đã hẹn ngày, mang thẻ sinh viên đến nhận linh kiện.';
    var finalHint = 'Nộp đường dẫn GitHub, slide, video giới thiệu và báo cáo khi làm xong.';
    if (finalStatus == 'Pending') finalHint = 'Đã nộp, chờ giảng viên xác nhận.';
    if (finalStatus == 'Returned') finalHint = 'Giảng viên trả lại bài nộp, sửa rồi nộp lại.';

    final steps = [
      ('Lập nhóm', !choosingOpen || p != null, 'Nhóm vẫn đổi thành viên được tới hết hạn chọn nhóm.', ''),
      ('Đăng ký đề tài', status == 'Submitted' || approved, projectHint, ''),
      ('GV duyệt đề tài', approved, 'Đề tài đang chờ giảng viên duyệt.', ''),
      ('Lab duyệt đơn', approved && (allLabAccepted || live.isEmpty), labAcceptHint, ''),
      (
        'Nhận linh kiện',
        approved && (received || live.isEmpty),
        borrowHint,
        approved && live.isEmpty ? 'Không mượn kho' : '',
      ),
      ('Nộp bài cuối', finalStatus == 'Accepted', finalHint, ''),
    ];
    final current = steps.indexWhere((s) => !s.$2);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionCaption('Tiến độ'),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
          child: Column(
            children: [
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
                          color: steps[i].$2
                              ? AppColors.success
                              : i == current
                              ? AppColors.primary
                              : AppColors.fill,
                        ),
                        child: steps[i].$2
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
                              style: AppText.body(color: steps[i].$2 ? AppColors.textMuted : AppColors.label)
                                  .copyWith(fontWeight: i == current ? FontWeight.w600 : FontWeight.w400),
                            ),
                            if (steps[i].$2 && steps[i].$4.isNotEmpty)
                              Text(steps[i].$4, style: AppText.footnote(color: AppColors.textMuted)),
                            if (i == current) Text(steps[i].$3, style: AppText.footnote(color: AppColors.primary)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              if (current == -1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text('Nhóm đã hoàn thành đề tài.', style: AppText.footnote(color: AppColors.success)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Team page in the style of a Contacts group: big avatar, members, pending invitations, invite and leave.
class TeamDetailScreen extends ConsumerWidget {
  const TeamDetailScreen({super.key, required this.teamId});

  final String teamId;

  Future<void> _act(BuildContext context, WidgetRef ref, Future<void> Function() call, String success) async {
    final ok = await runAction(context, call, success: success);
    if (ok) {
      ref.invalidate(teamProvider(teamId));
      ref.invalidate(myTeamProvider);
    }
  }

  Future<void> _invite(BuildContext context, WidgetRef ref, Team team) async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _InviteClassmatesScreen(teamId: team.id, classId: team.classId),
      ),
    );
    if (sent == true) {
      ref.invalidate(teamProvider(teamId));
      ref.invalidate(myTeamProvider);
    }
  }

  /// Leader taps a member: make them leader or remove them, from an iOS action sheet.
  void _memberActions(BuildContext context, WidgetRef ref, TeamMember m) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheet) => CupertinoActionSheet(
        title: Text(m.fullName),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(sheet);
              _act(context, ref, () async {
                await ref
                    .read(apiProvider)
                    .put('/api/teams/$teamId/leader', body: {'studentProfileId': m.studentProfileId});
              }, 'Đã gửi đề nghị, chờ ${m.fullName} xác nhận');
            },
            child: const Text('Đề nghị làm trưởng nhóm'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.pop(sheet);
              final ok = await confirmAction(context, 'Xóa ${m.fullName} khỏi nhóm?', confirm: 'Xóa');
              if (!ok || !context.mounted) return;
              await _act(context, ref, () async {
                await ref.read(apiProvider).delete('/api/teams/$teamId/members/${m.studentProfileId}');
              }, 'Đã xoá thành viên');
            },
            child: const Text('Xóa khỏi nhóm'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(onPressed: () => Navigator.pop(sheet), child: const Text('Huỷ')),
      ),
    );
  }

  /// The class lecturer taps a member: make them leader at once (the whole team is told) or take them out
  /// of the team (e.g. they dropped the course).
  void _lecturerMemberActions(BuildContext context, WidgetRef ref, Team team, TeamMember m) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheet) => CupertinoActionSheet(
        title: Text(m.fullName),
        actions: [
          if (!m.isLeader)
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.pop(sheet);
                final ok = await confirmAction(context, 'Đổi trưởng nhóm sang ${m.fullName}?', confirm: 'Đổi');
                if (!ok || !context.mounted) return;
                await _act(context, ref, () async {
                  await ref.read(apiProvider).put('/api/teams/$teamId/leader', body: {'studentProfileId': m.studentProfileId});
                }, 'Đã đổi trưởng nhóm');
              },
              child: const Text('Đặt làm trưởng nhóm'),
            ),
          if (!m.isLeader)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () async {
                Navigator.pop(sheet);
                final ok = await confirmAction(context, 'Đưa ${m.fullName} ra khỏi nhóm?', confirm: 'Đưa ra');
                if (!ok || !context.mounted) return;
                await _act(context, ref, () async {
                  await ref
                      .read(apiProvider)
                      .delete('/api/classes/${team.classId}/team-formation/members/${m.studentProfileId}');
                }, 'Đã đưa ${m.fullName} ra khỏi nhóm');
              },
              child: const Text('Đưa ra khỏi nhóm'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(onPressed: () => Navigator.pop(sheet), child: const Text('Huỷ')),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final isLecturer = user.hasRole('Lecturer');
    final value = ref.watch(teamProvider(teamId));
    return Scaffold(
      appBar: AppBar(title: const Text('Nhóm')),
      body: AsyncBody<Team>(
        value: value,
        onRefresh: () async => ref.invalidate(teamProvider(teamId)),
        builder: (team) {
          final me = team.memberByCode(user.studentCode);
          final iAmLeader = me != null && me.studentProfileId == team.leaderId;
          final accepted = team.members.where((m) => m.status == 'Accepted').toList();
          final pending = team.members.where((m) => m.status == 'Pending').toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Center(child: _TeamAvatar(team.teamName, size: 76)),
              const SizedBox(height: 10),
              Text(team.teamName, textAlign: TextAlign.center, style: AppText.title().copyWith(fontSize: 24)),
              Text(team.classCode, textAlign: TextAlign.center, style: AppText.subhead()),
              if (me != null && team.pendingLeaderId == me.studentProfileId) ...[
                const SectionCaption('Đề nghị làm trưởng nhóm'),
                GroupedSection(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('Bạn được đề nghị làm trưởng nhóm ${team.teamName}.', style: AppText.body()),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => _act(context, ref, () async {
                                    await ref
                                        .read(apiProvider)
                                        .post('/api/teams/$teamId/leader/respond', body: {'decision': 'Rejected'});
                                  }, 'Đã từ chối làm trưởng nhóm'),
                                  child: const Text('Từ chối'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton(
                                  onPressed: () => _act(context, ref, () async {
                                    await ref
                                        .read(apiProvider)
                                        .post('/api/teams/$teamId/leader/respond', body: {'decision': 'Accepted'});
                                  }, 'Bạn đã là trưởng nhóm'),
                                  child: const Text('Nhận'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              SectionCaption('Thành viên', trailing: Text('${accepted.length}', style: AppText.footnote())),
              GroupedSection(
                dividerIndent: 60,
                children: [
                  for (final m in accepted)
                    GroupedRow(
                      leading: Avatar(name: m.fullName, radius: 17),
                      title: m.fullName + (m.studentProfileId == me?.studentProfileId ? ' (Bạn)' : ''),
                      subtitle: m.studentCode,
                      trailing: m.isLeader ? Text('Trưởng nhóm', style: AppText.subhead()) : null,
                      onTap: isLecturer && !m.isLeader
                          ? () => _lecturerMemberActions(context, ref, team, m)
                          : iAmLeader && !m.isLeader
                          ? () => _memberActions(context, ref, m)
                          : null,
                    ),
                  if (iAmLeader && !team.isFull)
                    InkWell(
                      onTap: () => _invite(context, ref, team),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        child: Row(
                          children: [
                            const Icon(CupertinoIcons.plus_circle_fill, color: AppColors.success, size: 24),
                            const SizedBox(width: 12),
                            Text('Mời bạn cùng lớp', style: AppText.body(color: AppColors.primary)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              if (iAmLeader && team.isFull)
                SectionFooter('Nhóm đã đủ ${team.maxTeamSize ?? accepted.length} thành viên (tính cả lời mời đang chờ), không mời thêm được.'),
              if (iAmLeader && team.pendingLeaderFullName != null)
                SectionFooter('Đang chờ ${team.pendingLeaderFullName} xác nhận làm trưởng nhóm.')
              else if (iAmLeader && accepted.length > 1)
                const SectionFooter('Bấm vào thành viên để đề nghị làm trưởng nhóm hoặc xóa.'),
              if (pending.isNotEmpty) ...[
                SectionCaption('Lời mời đang chờ', trailing: Text('${pending.length}', style: AppText.footnote())),
                GroupedSection(
                  dividerIndent: 60,
                  children: [
                    for (final m in pending)
                      GroupedRow(
                        leading: const Icon(CupertinoIcons.clock, color: AppColors.warning, size: 26),
                        title: m.fullName,
                        subtitle: '${m.studentCode} · mời ${timeAgo(parseDate(m.json['invitedAt'])!)}',
                        trailing: iAmLeader
                            ? CupertinoButton(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(0, 32),
                                onPressed: () => _act(context, ref, () async {
                                  await ref
                                      .read(apiProvider)
                                      .delete('/api/teams/$teamId/invitations/${m.studentProfileId}');
                                }, 'Đã huỷ lời mời'),
                                child: Text('Hủy', style: AppText.body(color: AppColors.danger)),
                              )
                            : null,
                      ),
                  ],
                ),
              ],
              // Lecturers / admins view the team read-only: only members can leave.
              if (me != null) ...[
              const SizedBox(height: 28),
              GroupedSection(
                children: [
                  InkWell(
                    onTap: () async {
                      final sure = await confirmAction(
                        context,
                        iAmLeader
                            ? 'Rời ${team.teamName}? Trưởng nhóm phải chuyển quyền cho người khác trước.'
                            : 'Rời ${team.teamName}?',
                        confirm: 'Rời nhóm',
                      );
                      if (!sure || !context.mounted) return;
                      final ok = await runAction(context, () async {
                        await ref.read(apiProvider).post('/api/teams/$teamId/leave');
                      }, success: 'Đã rời nhóm');
                      if (ok && context.mounted) {
                        ref.invalidate(myTeamProvider);
                        closePage(context);
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      child: Center(
                        child: Text('Rời nhóm', style: AppText.body(color: AppColors.danger)),
                      ),
                    ),
                  ),
                ],
              ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Classmates the team leader can still invite.
final teamCandidatesProvider = FutureProvider.autoDispose.family<List<Json>, String>((ref, classId) {
  return ref.watch(apiProvider).getList('/api/classes/$classId/team-candidates', (j) => j);
});

/// Pick several classmates without a team and invite them in one go (leader only).
class _InviteClassmatesScreen extends ConsumerStatefulWidget {
  const _InviteClassmatesScreen({required this.teamId, required this.classId});

  final String teamId;
  final String classId;

  @override
  ConsumerState<_InviteClassmatesScreen> createState() => _InviteClassmatesScreenState();
}

class _InviteClassmatesScreenState extends ConsumerState<_InviteClassmatesScreen> {
  final _selected = <String>{};
  bool _sending = false;

  Future<void> _send() async {
    if (_selected.isEmpty || _sending) return;
    setState(() => _sending = true);
    final api = ref.read(apiProvider);
    var sent = 0;
    for (final id in _selected) {
      try {
        await api.post('/api/teams/${widget.teamId}/invitations', body: {'studentProfileId': id});
        sent++;
      } on ApiException catch (e) {
        if (mounted) showMessage(context, e.message, error: true);
      }
    }
    if (!mounted) return;
    if (sent > 0) {
      HapticFeedback.mediumImpact();
      showMessage(context, 'Đã gửi $sent lời mời');
    }
    Navigator.pop(context, sent > 0);
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(teamCandidatesProvider(widget.classId));
    final candidates = value.value;
    // Someone who just joined another team disappears from the list, so drop them from the selection too.
    if (candidates != null) _selected.retainAll(candidates.map((c) => c['studentProfileId']));
    final canSend = _selected.isNotEmpty && !_sending;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 84,
        leading: CupertinoButton(
          padding: const EdgeInsets.only(left: 16),
          onPressed: () => Navigator.pop(context),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('Hủy', style: AppText.body(color: AppColors.primary)),
          ),
        ),
        title: const Text('Mời'),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.only(left: 8, right: 16),
            onPressed: canSend ? _send : null,
            child: _sending
                ? const CupertinoActivityIndicator()
                : Text(
                    _selected.isEmpty ? 'Gửi' : 'Gửi (${_selected.length})',
                    style: AppText.headline(color: canSend ? AppColors.primary : const Color(0xFFC4C4C7)),
                  ),
          ),
        ],
      ),
      body: candidates == null
          ? (value.hasError
              ? ErrorView(value.error!, onRetry: () async => ref.invalidate(teamCandidatesProvider(widget.classId)))
              : const Center(child: CupertinoActivityIndicator(radius: 13)))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
              children: [
                const SectionCaption('Bạn cùng lớp chưa có nhóm'),
                if (candidates.isEmpty)
                  GroupedSection(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text('Mọi người trong lớp đều đã có nhóm.', style: AppText.subhead()),
                      ),
                    ],
                  )
                else
                  GroupedSection(
                    dividerIndent: 60,
                    children: [
                      for (final c in candidates)
                        Builder(
                          builder: (context) {
                            final id = c['studentProfileId'] as String;
                            final picked = _selected.contains(id);
                            return GroupedRow(
                              leading: Avatar(name: c['fullName'] as String, radius: 16),
                              title: c['fullName'] as String,
                              subtitle: [c['studentCode'], c['major']].whereType<String>().join(' · '),
                              trailing: Icon(
                                picked ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
                                color: picked ? AppColors.primary : const Color(0xFFC7C7CC),
                                size: 24,
                              ),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => picked ? _selected.remove(id) : _selected.add(id));
                              },
                            );
                          },
                        ),
                    ],
                  ),
                const SectionFooter('Bạn sẽ vào nhóm sau khi chấp nhận.'),
              ],
            ),
    );
  }
}

/// Team invitations, laid out like invites in iOS apps: pending ones as cards with Decline / Accept
/// capsules, answered ones in a compact "Earlier" list.
class TeamInvitationsScreen extends ConsumerStatefulWidget {
  const TeamInvitationsScreen({super.key});

  @override
  ConsumerState<TeamInvitationsScreen> createState() => _TeamInvitationsScreenState();
}

class _TeamInvitationsScreenState extends ConsumerState<TeamInvitationsScreen> {
  /// Team ids with a request in flight, so their buttons show a spinner.
  final _busy = <String>{};

  Future<void> _respond(TeamInvitation inv, bool accept) async {
    if (!accept) {
      final sure = await showCupertinoDialog<bool>(
        context: context,
        builder: (dialog) => CupertinoAlertDialog(
          title: Text('Từ chối ${inv.teamName}?'),
          content: Text('${inv.leaderFullName} sẽ biết bạn đã từ chối.'),
          actions: [
            CupertinoDialogAction(onPressed: () => Navigator.pop(dialog, false), child: const Text('Hủy')),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Từ chối'),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    setState(() => _busy.add(inv.teamId));
    final ok = await runAction(context, () async {
      await ref
          .read(apiProvider)
          .put('/api/team-invitations/${inv.teamId}/response', body: {'decision': accept ? 'Accepted' : 'Rejected'});
    }, success: accept ? 'Đã tham gia ${inv.teamName}' : 'Đã từ chối lời mời');
    if (!mounted) return;
    setState(() => _busy.remove(inv.teamId));
    if (ok) {
      HapticFeedback.mediumImpact();
      ref.invalidate(invitationsProvider);
      ref.invalidate(myTeamProvider);
      ref.invalidate(classProjectsProvider);
      ref.invalidate(myClassesProvider);
      // Joined: show the new team right away instead of leaving the user on the invitation list.
      if (accept && mounted) context.pushReplacement('/teams/${inv.teamId}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(invitationsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Lời mời')),
      body: AsyncBody<List<TeamInvitation>>(
        value: value,
        onRefresh: () async => ref.invalidate(invitationsProvider),
        builder: (list) {
          if (list.isEmpty) {
            return ListView(
              children: const [
                SizedBox(height: 80),
                EmptyView(
                  'Chưa có lời mời.\nLời mời từ trưởng nhóm sẽ hiện ở đây.',
                  icon: CupertinoIcons.envelope_open,
                ),
              ],
            );
          }
          final pending = list.where((i) => i.status == 'Pending').toList();
          final earlier = list.where((i) => i.status != 'Pending').toList();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              if (pending.isNotEmpty) ...[
                const SectionCaption('Đang chờ'),
                for (final inv in pending)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _InvitationCard(
                      inv: inv,
                      busy: _busy.contains(inv.teamId),
                      onAccept: () => _respond(inv, true),
                      onDecline: () => _respond(inv, false),
                    ),
                  ),
              ],
              if (earlier.isNotEmpty) ...[
                const SectionCaption('Trước đó'),
                GroupedSection(
                  dividerIndent: 64,
                  children: [
                    for (final inv in earlier)
                      GroupedRow(
                        leading: _TeamAvatar(inv.teamName, size: 36),
                        title: inv.teamName,
                        subtitle: '${inv.status == 'Accepted' ? 'Đã chấp nhận' : 'Đã từ chối'} · ${timeAgo(inv.invitedAt)}',
                      ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _InvitationCard extends StatelessWidget {
  const _InvitationCard({required this.inv, required this.busy, required this.onAccept, required this.onDecline});

  final TeamInvitation inv;
  final bool busy;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _TeamAvatar(inv.teamName),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(inv.teamName, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.headline()),
                    const SizedBox(height: 1),
                    Text(
                      '${inv.leaderFullName} đã mời bạn · ${timeAgo(inv.invitedAt)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.footnote(),
                    ),
                    Text(inv.classCode, style: AppText.footnote()),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _Capsule(
                  label: 'Từ chối',
                  background: AppColors.fill,
                  foreground: AppColors.label,
                  onTap: busy ? null : onDecline,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _Capsule(
                  label: 'Chấp nhận',
                  background: AppColors.primary,
                  foreground: Colors.white,
                  busy: busy,
                  onTap: busy ? null : onAccept,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Small rounded iOS button (36 pt tall) used in pairs.
class _Capsule extends StatelessWidget {
  const _Capsule({
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.busy = false,
  });

  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(0, 36),
      color: background,
      disabledColor: background.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(18),
      onPressed: onTap,
      child: busy
          ? CupertinoActivityIndicator(color: foreground)
          : Text(label, style: AppText.headline(color: foreground).copyWith(fontSize: 15)),
    );
  }
}

/// Round team picture: up to two initials on the purple gradient used for teams.
class _TeamAvatar extends StatelessWidget {
  const _TeamAvatar(this.name, {this.size = 48});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initials = name.trim().split(RegExp(r'\s+|_')).where((w) => w.isNotEmpty).map((w) => w[0]).take(2).join();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF7D7AFF), AppColors.indigo],
        ),
      ),
      child: Text(
        initials.toUpperCase(),
        style: AppText.headline(color: Colors.white).copyWith(fontSize: size * 0.36),
      ),
    );
  }
}

/// "New Team" sheet in two steps on one page, like New Group in iOS Contacts:
/// 1. name the team and create it (the student becomes leader),
/// 2. tick classmates to invite (the candidate list is only available to a leader).
/// Pops `true` once the team exists.
class CreateTeamScreen extends ConsumerStatefulWidget {
  const CreateTeamScreen({super.key, required this.classId});

  final String classId;

  @override
  ConsumerState<CreateTeamScreen> createState() => _CreateTeamScreenState();
}

class _CreateTeamScreenState extends ConsumerState<CreateTeamScreen> {
  final _name = TextEditingController();
  bool _busy = false;

  /// Set once the team is created; switches the page to the invite step.
  String? _teamId;
  List<Json>? _candidates;
  final _selected = <String>{};

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _canCreate => _name.text.trim().isNotEmpty && !_busy;

  Future<void> _create() async {
    if (!_canCreate) return;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final api = ref.read(apiProvider);
    Json? team;
    final ok = await runAction(context, () async {
      team = await api.post('/api/classes/${widget.classId}/teams', body: {'teamName': _name.text.trim()}) as Json;
    });
    if (!mounted) return;
    if (!ok) {
      setState(() => _busy = false);
      return;
    }
    HapticFeedback.mediumImpact();
    ref.invalidate(myTeamProvider(widget.classId));
    setState(() {
      _busy = false;
      _teamId = team!['teamId'] as String;
    });
    try {
      final list = await api.getList('/api/classes/${widget.classId}/team-candidates', (j) => j);
      if (mounted) setState(() => _candidates = list);
    } on ApiException {
      if (mounted) setState(() => _candidates = const []);
    }
  }

  Future<void> _sendInvites() async {
    if (_selected.isEmpty || _busy) return;
    setState(() => _busy = true);
    final api = ref.read(apiProvider);
    var sent = 0;
    for (final id in _selected) {
      try {
        await api.post('/api/teams/$_teamId/invitations', body: {'studentProfileId': id});
        sent++;
      } on ApiException catch (e) {
        if (mounted) showMessage(context, e.message, error: true);
      }
    }
    if (!mounted) return;
    if (sent > 0) showMessage(context, 'Đã gửi $sent lời mời');
    closePage(context, true);
  }

  String get _initials {
    final words = _name.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return words.map((w) => w[0]).take(2).join().toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final created = _teamId != null;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leadingWidth: 84,
        leading: created
            ? null
            : CupertinoButton(
                padding: const EdgeInsets.only(left: 16),
                onPressed: () => closePage(context),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Hủy', style: AppText.body(color: AppColors.primary)),
                ),
              ),
        title: Text(created ? 'Mời bạn cùng lớp' : 'Nhóm mới'),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.only(right: 16, left: 8),
            onPressed: created ? () => closePage(context, true) : (_canCreate ? _create : null),
            child: _busy && !created
                ? const CupertinoActivityIndicator()
                : Text(
                    created ? 'Xong' : 'Tạo',
                    style: AppText.headline(color: created || _canCreate ? AppColors.primary : const Color(0xFFC4C4C7)),
                  ),
          ),
        ],
      ),
      body: AnimatedSwitcher(duration: const Duration(milliseconds: 280), child: created ? _inviteStep() : _nameStep()),
      bottomNavigationBar: created && _selected.isNotEmpty
          ? BottomActions([
              FilledButton(
                onPressed: _busy ? null : _sendInvites,
                child: _busy
                    ? const CupertinoActivityIndicator(color: Colors.white)
                    : Text('Gửi ${_selected.length} lời mời'),
              ),
            ])
          : null,
    );
  }

  Widget _nameStep() {
    final classInfo = ref.watch(classProvider(widget.classId)).value;
    final pending = (ref.watch(invitationsProvider).value ?? []).where((i) => i.status == 'Pending').length;
    final initials = _initials;

    return ListView(
      key: const ValueKey('name'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: initials.isEmpty
                    ? const [Color(0xFFC7C7CC), Color(0xFFAEAEB2)]
                    : const [Color(0xFF7D7AFF), AppColors.indigo],
              ),
            ),
            alignment: Alignment.center,
            child: initials.isEmpty
                ? const Icon(CupertinoIcons.person_3_fill, color: Colors.white, size: 40)
                : Text(initials, style: AppText.largeTitle(color: Colors.white).copyWith(fontSize: 32)),
          ),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _name,
          autofocus: true,
          maxLength: 100,
          textAlign: TextAlign.center,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          style: AppText.headline().copyWith(fontSize: 18),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _create(),
          // iOS text fields show no focus ring; the caret is enough.
          decoration: InputDecoration(
            hintText: 'Tên nhóm',
            counterText: '',
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SectionCaption('Lớp'),
        GroupedSection(
          children: [
            GroupedRow(
              leading: const SettingsIcon(CupertinoIcons.book_fill, AppColors.indigo),
              title: classInfo?.classCode ?? '…',
              // The course name repeats the class code, so only the lecturer is shown underneath.
              subtitle: classInfo?.instructorName,
            ),
          ],
        ),
        const SectionFooter('Bạn sẽ là trưởng nhóm. Sau đó bạn có thể mời các bạn chưa có nhóm.'),
        if (pending > 0) ...[
          const SectionCaption('Hoặc'),
          GroupedSection(
            children: [
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.envelope_fill, AppColors.primary),
                title: 'Vào nhóm đã mời bạn',
                trailing: _Count(pending),
                onTap: () async {
                  await context.push('/team-invitations');
                  if (!mounted) return;
                  ref.invalidate(myTeamProvider(widget.classId));
                  final team = await ref.read(myTeamProvider(widget.classId).future);
                  if (team != null && mounted) closePage(context, true);
                },
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _inviteStep() {
    final candidates = _candidates;
    return ListView(
      key: const ValueKey('invite'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Row(
          children: [
            const Icon(CupertinoIcons.checkmark_circle_fill, color: AppColors.success, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Đã tạo “${_name.text.trim()}”', style: AppText.headline(), overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text('Chọn bạn để mời. Bạn sẽ vào nhóm sau khi chấp nhận.', style: AppText.subhead()),
        const SectionCaption('Bạn cùng lớp chưa có nhóm'),
        if (candidates == null)
          const Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator())
        else if (candidates.isEmpty)
          GroupedSection(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Mọi người trong lớp đều đã có nhóm.', style: AppText.subhead()),
              ),
            ],
          )
        else
          GroupedSection(
            dividerIndent: 60,
            children: [
              for (final c in candidates)
                Builder(
                  builder: (context) {
                    final id = c['studentProfileId'] as String;
                    final picked = _selected.contains(id);
                    return GroupedRow(
                      leading: Avatar(name: c['fullName'] as String, radius: 16),
                      title: c['fullName'] as String,
                      subtitle: [c['studentCode'], c['major']].whereType<String>().join(' · '),
                      trailing: Icon(
                        picked ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
                        color: picked ? AppColors.primary : const Color(0xFFC7C7CC),
                        size: 24,
                      ),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => picked ? _selected.remove(id) : _selected.add(id));
                      },
                    );
                  },
                ),
            ],
          ),
        const SectionFooter('Bạn cũng có thể mời sau ở trang nhóm.'),
      ],
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(10)),
      child: Text(
        '$count',
        style: AppText.footnote(color: Colors.white, weight: FontWeight.w700),
      ),
    );
  }
}
