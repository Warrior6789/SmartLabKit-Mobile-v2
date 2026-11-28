import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../teams/team_screens.dart';
import 'lecturer_screens.dart';

void _refreshClass(WidgetRef ref, String classId) {
  ref.invalidate(teamFormationProvider(classId));
  ref.invalidate(classStudentsProvider(classId));
  ref.invalidate(classProjectsProvider(classId));
}

/// "Chia nhóm" block on the lecturer's class page: team size and deadline, end team choosing early,
/// and the auto split once choosing has ended. Manual placement and moves stay on the web.
class TeamFormationSection extends ConsumerWidget {
  const TeamFormationSection({super.key, required this.classId});

  final String classId;

  Future<void> _close(BuildContext context, WidgetRef ref) async {
    final sure = await confirmAction(
      context,
      'Kết thúc chọn nhóm ngay? Sinh viên không tự đổi nhóm được nữa, lời mời chưa trả lời bị hủy.',
      confirm: 'Kết thúc',
    );
    if (!sure || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/classes/$classId/team-formation/close');
    }, success: 'Đã kết thúc chọn nhóm');
    if (ok) _refreshClass(ref, classId);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final f = ref.watch(teamFormationProvider(classId)).value;
    if (f == null) return const SizedBox.shrink();
    final min = f['minTeamSize'] as int?;
    final max = f['maxTeamSize'] as int?;
    final deadline = parseDate(f['deadline']);
    final open = f['studentsCanChangeTeams'] == true;
    final configured = min != null && max != null;
    final unassigned = f['unassignedCount'] as int? ?? 0;
    final underMin = f['underMinTeamCount'] as int? ?? 0;

    var state = 'Chưa mở chọn nhóm';
    var stateColor = AppColors.textMuted;
    if (configured && open) {
      state = 'Đang chọn nhóm';
      stateColor = AppColors.success;
    } else if (configured) {
      state = 'Đã hết hạn chọn nhóm';
      stateColor = AppColors.warning;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCaption('Chia nhóm', trailing: Text(state, style: AppText.footnote(color: stateColor))),
        GroupedSection(
          children: [
            ValueRow('Số người mỗi nhóm', configured ? '$min – $max' : 'Chưa đặt'),
            ValueRow('Hạn chọn nhóm', deadline == null ? 'Chưa đặt' : formatDateTime(deadline)),
            if (configured) ValueRow('Chưa có nhóm', '$unassigned sinh viên', color: unassigned > 0 ? AppColors.warning : null),
            if (configured && underMin > 0) ValueRow('Nhóm thiếu người', '$underMin nhóm', color: AppColors.warning),
            GroupedRow(
              leading: const SettingsIcon(CupertinoIcons.slider_horizontal_3, AppColors.primary),
              title: configured ? 'Sửa cài đặt' : 'Đặt cỡ nhóm và hạn chót',
              onTap: () async {
                await Navigator.of(context).push(
                  CupertinoPageRoute<void>(builder: (_) => TeamFormationSettingsScreen(classId: classId, formation: f)),
                );
                _refreshClass(ref, classId);
              },
            ),
            if (configured && open)
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.stop_circle_fill, AppColors.warning),
                title: 'Kết thúc chọn nhóm sớm',
                chevron: false,
                onTap: () => _close(context, ref),
              ),
            if (configured && !open && (unassigned > 0 || underMin > 0))
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.wand_stars, AppColors.indigo),
                title: 'Chia nhóm tự động',
                subtitle: 'Xem trước rồi áp dụng',
                onTap: () async {
                  await Navigator.of(context).push(
                    CupertinoPageRoute<void>(builder: (_) => AutoAssignPreviewScreen(classId: classId)),
                  );
                  _refreshClass(ref, classId);
                },
              ),
          ],
        ),
        if (configured && open)
          const SectionFooter('Hết hạn (hoặc kết thúc sớm) thì giảng viên mới chia tự động các bạn chưa có nhóm.'),
      ],
    );
  }
}

/// Min / max team size and the deadline (the end of the chosen day). Students of the class are told.
class TeamFormationSettingsScreen extends ConsumerStatefulWidget {
  const TeamFormationSettingsScreen({super.key, required this.classId, required this.formation});

  final String classId;
  final Json formation;

  @override
  ConsumerState<TeamFormationSettingsScreen> createState() => _TeamFormationSettingsScreenState();
}

class _TeamFormationSettingsScreenState extends ConsumerState<TeamFormationSettingsScreen> {
  late int _min = widget.formation['minTeamSize'] as int? ?? 3;
  late int _max = widget.formation['maxTeamSize'] as int? ?? 5;
  late DateTime? _day = _initialDay();
  bool _saving = false;

  DateTime? _initialDay() {
    final d = parseDate(widget.formation['deadline'])?.toLocal();
    return d == null ? null : DateTime(d.year, d.month, d.day);
  }

  Widget _stepper(String label, int value, int low, int high, ValueChanged<int> onChanged) {
    return GroupedRow(
      title: label,
      chevron: false,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(36, 36),
            onPressed: value > low ? () => onChanged(value - 1) : null,
            child: const Icon(CupertinoIcons.minus_circle, size: 26),
          ),
          SizedBox(width: 32, child: Text('$value', textAlign: TextAlign.center, style: AppText.headline())),
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(36, 36),
            onPressed: value < high ? () => onChanged(value + 1) : null,
            child: const Icon(CupertinoIcons.plus_circle, size: 26),
          ),
        ],
      ),
    );
  }

  Future<void> _pickDay() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final current = _day;
    final day = await pickDate(
      context,
      title: 'Hạn chọn nhóm',
      initial: current != null && !current.isBefore(today) ? current : today.add(const Duration(days: 7)),
      minimum: today,
      maximum: DateTime(today.year + 1, today.month, today.day),
    );
    if (day != null) setState(() => _day = day);
  }

  Future<void> _save() async {
    final day = _day;
    if (day == null) return showMessage(context, 'Chọn hạn chọn nhóm', error: true);
    setState(() => _saving = true);
    final deadline = DateTime(day.year, day.month, day.day, 23, 59);
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).put('/api/classes/${widget.classId}/team-formation/settings', body: {
        'minTeamSize': _min,
        'maxTeamSize': _max,
        'deadline': deadline.toUtc().toIso8601String(),
      });
    }, success: 'Đã lưu, sinh viên của lớp được báo');
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cài đặt chia nhóm')),
      bottomNavigationBar: BottomActions([
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Đang lưu…' : 'Lưu')),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          const SectionCaption('Số người mỗi nhóm'),
          GroupedSection(
            children: [
              _stepper('Tối thiểu', _min, 1, _max, (v) => setState(() => _min = v)),
              _stepper('Tối đa', _max, _min, 20, (v) => setState(() => _max = v)),
            ],
          ),
          const SectionCaption('Hạn chọn nhóm'),
          GroupedSection(
            children: [
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.calendar, AppColors.primary),
                title: _day == null ? 'Chọn ngày' : formatDate(_day!),
                subtitle: _day == null ? null : 'Hết hạn lúc 23:59 ngày này',
                onTap: _pickDay,
              ),
            ],
          ),
          const SectionFooter('Tới hạn, sinh viên không tự đổi nhóm được nữa; giảng viên chia tự động các bạn còn lại.'),
        ],
      ),
    );
  }
}

/// Suggested split from the server (nothing saved yet); "Áp dụng" sends it back as assignments.
class AutoAssignPreviewScreen extends ConsumerStatefulWidget {
  const AutoAssignPreviewScreen({super.key, required this.classId});

  final String classId;

  @override
  ConsumerState<AutoAssignPreviewScreen> createState() => _AutoAssignPreviewScreenState();
}

class _AutoAssignPreviewScreenState extends ConsumerState<AutoAssignPreviewScreen> {
  late Future<Json> _preview = _load();
  bool _saving = false;

  Future<Json> _load() async =>
      await ref.read(apiProvider).get('/api/classes/${widget.classId}/team-formation/auto-assign/preview') as Json;

  List<Json> _list(Object? v) => [for (final e in v as List? ?? const []) e as Json];

  String _names(Object? students) => _list(students).map((s) => s['fullName']).join(', ');

  Future<void> _apply(Json p) async {
    final exceed = p['requiresExceedMax'] == true;
    if (exceed &&
        !await confirmAction(context, 'Một số nhóm sẽ vượt số người tối đa. Vẫn áp dụng?', confirm: 'Áp dụng')) {
      return;
    }
    if (!mounted) return;
    setState(() => _saving = true);
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/classes/${widget.classId}/team-formation/assignments', body: {
        'existingTeams': [
          for (final t in _list(p['existingTeams']))
            {
              'teamId': t['teamId'],
              'studentProfileIds': [for (final s in _list(t['addedStudents'])) s['studentProfileId']],
            },
        ],
        'newTeams': [
          for (final t in _list(p['newTeams']))
            {
              'teamName': t['teamName'],
              'leaderStudentProfileId': t['leaderStudentProfileId'],
              'studentProfileIds': [for (final s in _list(t['students'])) s['studentProfileId']],
            },
        ],
        'merges': [
          for (final m in _list(p['merges'])) {'sourceTeamId': m['sourceTeamId'], 'targetTeamId': m['targetTeamId']},
        ],
        'allowExceedMax': exceed,
      });
    }, success: 'Đã chia nhóm, sinh viên được báo');
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Json>(
      future: _preview,
      builder: (context, snap) {
        final p = snap.data;
        final existing = _list(p?['existingTeams']).where((t) => _list(t['addedStudents']).isNotEmpty).toList();
        final created = _list(p?['newTeams']);
        final merges = _list(p?['merges']);
        final unplaced = _list(p?['unplacedStudents']);
        final warnings = [for (final w in p?['warnings'] as List? ?? const []) '$w'];
        final nothing = p != null && existing.isEmpty && created.isEmpty && merges.isEmpty;

        return Scaffold(
          appBar: AppBar(title: const Text('Chia nhóm tự động')),
          bottomNavigationBar: p == null || nothing
              ? null
              : BottomActions([
                  FilledButton(onPressed: _saving ? null : () => _apply(p), child: Text(_saving ? 'Đang áp dụng…' : 'Áp dụng')),
                ]),
          body: snap.hasError
              ? ErrorView(snap.error!)
              : p == null
              ? const Center(child: CupertinoActivityIndicator())
              : RefreshIndicator(
                  onRefresh: () async => setState(() => _preview = _load()),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      if (nothing)
                        GroupedSection(children: [
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text('Không có gì cần chia: mọi sinh viên đã có nhóm đủ người.', style: AppText.subhead()),
                          ),
                        ]),
                      if (created.isNotEmpty) ...[
                        SectionCaption('Nhóm mới', trailing: Text('${created.length}', style: AppText.footnote())),
                        GroupedSection(
                          children: [
                            for (final t in created)
                              GroupedRow(
                                leading: const SettingsIcon(CupertinoIcons.person_3_fill, AppColors.success),
                                title: t['teamName'] as String,
                                subtitle: _names(t['students']),
                                chevron: false,
                              ),
                          ],
                        ),
                      ],
                      if (existing.isNotEmpty) ...[
                        const SectionCaption('Thêm vào nhóm có sẵn'),
                        GroupedSection(
                          children: [
                            for (final t in existing)
                              GroupedRow(
                                leading: const SettingsIcon(CupertinoIcons.person_add_solid, AppColors.primary),
                                title: '${t['teamName']} (${t['currentCount']} người)',
                                subtitle: '+ ${_names(t['addedStudents'])}',
                                chevron: false,
                              ),
                          ],
                        ),
                      ],
                      if (merges.isNotEmpty) ...[
                        const SectionCaption('Gộp nhóm thiếu người'),
                        GroupedSection(
                          children: [
                            for (final m in merges)
                              GroupedRow(
                                leading: const SettingsIcon(CupertinoIcons.arrow_merge, AppColors.warning),
                                title: '${m['sourceTeamName']} → ${m['targetTeamName']}',
                                subtitle: _names(m['members']),
                                chevron: false,
                              ),
                          ],
                        ),
                      ],
                      if (unplaced.isNotEmpty) ...[
                        const SectionCaption('Chưa xếp được'),
                        GroupedSection(
                          children: [
                            for (final s in unplaced)
                              GroupedRow(title: s['fullName'] as String, subtitle: s['studentCode'] as String?, chevron: false),
                          ],
                        ),
                        const SectionFooter('Các bạn này giảng viên xếp tay trên web.'),
                      ],
                      for (final w in warnings)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(w, style: AppText.footnote(color: AppColors.warning)),
                        ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}
