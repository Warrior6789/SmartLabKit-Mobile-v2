import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';
import '../staff/staff_pickers.dart';

typedef IssueQuery = ({String? status});

/// First page of issue reports; [PagedList] loads the rest on scroll.
final issuesProvider = FutureProvider.autoDispose.family<Paged<IssueReport>, IssueQuery>((ref, q) {
  return _loadIssues(ref.watch(apiProvider), q, 1);
});

Future<Paged<IssueReport>> _loadIssues(ApiClient api, IssueQuery q, int page) {
  return api.getPaged(
    '/api/issue-reports',
    IssueReport.new,
    query: {'status': q.status},
    page: page,
    size: kPageSize,
  );
}

final issueDetailProvider = FutureProvider.autoDispose.family<IssueReport, String>((ref, id) async {
  return IssueReport(await ref.watch(apiProvider).get('/api/issue-reports/$id') as Json);
});

const issueStatuses = ['Open', 'Confirmed', 'Rejected', 'Cancelled'];

IconData _typeIcon(String type) => switch (type) {
      'Burnt' => CupertinoIcons.flame_fill,
      'Lost' => CupertinoIcons.question,
      _ => CupertinoIcons.exclamationmark_triangle_fill,
    };

class IssueListScreen extends ConsumerStatefulWidget {
  const IssueListScreen({super.key, required this.mine});

  /// Student: the issues on units their team borrowed (the API limits them). Lab Staff: those of their labs.
  final bool mine;

  @override
  ConsumerState<IssueListScreen> createState() => _IssueListScreenState();
}

class _IssueListScreenState extends ConsumerState<IssueListScreen> {
  String? _status;

  @override
  Widget build(BuildContext context) {
    final query = (status: _status);
    final value = ref.watch(issuesProvider(query));
    final filters = FilterBar(
      labels: const ['All', ...issueStatuses],
      selected: _status ?? 'All',
      onSelected: (s) => setState(() => _status = s == 'All' ? null : s),
    );

    return Scaffold(
      // Lab Staff tab: filters and bell share the top row. Student: pushed page with a title.
      appBar: widget.mine ? AppBar(title: const Text('Sự cố thiết bị')) : null,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            if (widget.mine)
              filters
            else
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 4),
                child: Row(children: [
                  Expanded(child: filters),
                  IconButton(
                    tooltip: 'Ghi nhận sự cố',
                    onPressed: () => context.push('/issues/new'),
                    icon: const Icon(CupertinoIcons.add),
                  ),
                  // Lab Staff: summary of the issues in their labs.
                  if (ref.watch(sessionProvider).user?.can(Permissions.reportView) ?? false)
                    IconButton(
                      tooltip: 'Báo cáo sự cố',
                      onPressed: () async {
                        // The report's "Chưa xử lý" tile comes back with 'Open': show the open issues.
                        final status = await context.push<String>('/reports/issues');
                        if (status != null && mounted) setState(() => _status = status);
                      },
                      icon: const Icon(CupertinoIcons.chart_pie),
                    ),
                  const NotificationBell(),
                ]),
              ),
            Expanded(
              child: AsyncBody<Paged<IssueReport>>(
                value: value,
                onRefresh: () async => ref.invalidate(issuesProvider(query)),
                builder: (page) {
                  if (page.items.isEmpty) {
                    return ListView(children: const [
                      SizedBox(height: 60),
                      EmptyView('Không có sự cố', icon: CupertinoIcons.checkmark_shield),
                    ]);
                  }
                  return PagedList<IssueReport>(
                    firstPage: page,
                    loadPage: (p) => _loadIssues(ref.read(apiProvider), query, p),
                    build: (items) => [
                      GroupedSection(
                        dividerIndent: 72,
                        children: [for (final i in items) _IssueRow(i, showReporter: !widget.mine)],
                      ),
                      if (widget.mine)
                        const SectionFooter(
                          'Thiết bị hỏng thì mang tới lab đã mượn (mất thì báo nhân viên lab) để được kiểm tra, '
                          'ghi nhận và đổi thiết bị khác nếu còn.',
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IssueRow extends StatelessWidget {
  const _IssueRow(this.issue, {required this.showReporter});

  final IssueReport issue;
  final bool showReporter;

  @override
  Widget build(BuildContext context) {
    final color = StatusBadge.colorOf(issue.issueType);
    return GroupedRow(
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 44,
          height: 44,
          child: issue.imageUrl == null
              ? ColoredBox(color: color, child: Icon(_typeIcon(issue.issueType), color: Colors.white, size: 22))
              : Image.network(issue.imageUrl!, fit: BoxFit.cover),
        ),
      ),
      title: issue.componentName ?? issue.itemCode ?? 'Không rõ món',
      subtitle: [
        issue.issueType,
        if (issue.itemCode != null) issue.itemCode!,
        if (showReporter && issue.reportedByName != null) issue.reportedByName!,
        timeAgo(issue.createdAt),
      ].join(' · '),
      trailing: StatusBadge(issue.status),
      onTap: () => context.push('/issues/${issue.id}'),
    );
  }
}

class IssueDetailScreen extends ConsumerWidget {
  const IssueDetailScreen({super.key, required this.id});

  final String id;

  Future<void> _resolve(BuildContext context, WidgetRef ref, String result) async {
    final note = await askText(context,
        title: result == 'Confirmed' ? 'Xác nhận sự cố' : 'Từ chối sự cố',
        label: 'Ghi chú xử lý${result == 'Confirmed' ? ' (không bắt buộc)' : ''}',
        required: result == 'Rejected',
        confirm: result == 'Confirmed' ? 'Xác nhận' : 'Từ chối');
    if (note == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/issue-reports/$id/resolve',
          body: {'result': result, 'note': note.isEmpty ? null : note});
    }, success: result == 'Confirmed' ? 'Đã xác nhận sự cố' : 'Đã bác bỏ báo cáo');
    if (ok) {
      ref.invalidate(issueDetailProvider(id));
      ref.invalidate(issuesProvider);
      // Resolved: nothing left to do here, back to the Issues list.
      if (context.mounted) closePage(context);
    }
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final sure = await confirmAction(context, 'Hủy báo cáo sự cố này?', confirm: 'Hủy báo cáo');
    if (!sure || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/issue-reports/$id/cancel');
    }, success: 'Đã huỷ báo cáo');
    if (ok) {
      ref.invalidate(issueDetailProvider(id));
      ref.invalidate(issuesProvider);
      if (context.mounted) closePage(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final value = ref.watch(issueDetailProvider(id));
    final issue = value.value;
    final canResolve = issue != null &&
        issue.status == 'Open' &&
        user.can(Permissions.issueResolve) &&
        (user.hasRole(Roles.labStaff) || user.hasRole(Roles.admin));
    final canCancel = issue != null && issue.status == 'Open' && issue.json['reportedById'] == user.userId;
    // A unit still on loan is confirmed when it comes back: the API refuses a direct Confirm for it.
    final loanRequestId = issue?.borrowContext?['borrowRequestId'] as String?;

    return Scaffold(
      appBar: AppBar(title: const Text('Báo cáo sự cố')),
      bottomNavigationBar: canResolve
          ? BottomActions([
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  backgroundColor: AppColors.danger.withValues(alpha: 0.1),
                ),
                onPressed: () => _resolve(context, ref, 'Rejected'),
                child: const Text('Từ chối'),
              ),
              if (loanRequestId != null)
                FilledButton(
                  onPressed: () async {
                    await context.push('/staff/borrow/$loanRequestId');
                    ref.invalidate(issueDetailProvider(id));
                  },
                  child: const Text('Kiểm tra khi nhận trả'),
                )
              else
                FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.success),
                  onPressed: () => _resolve(context, ref, 'Confirmed'),
                  child: const Text('Xác nhận'),
                ),
            ])
          : null,
      body: AsyncBody<IssueReport>(
        value: value,
        onRefresh: () async => ref.invalidate(issueDetailProvider(id)),
        builder: (issue) {
          final item = issue.item;
          final borrow = issue.borrowContext;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Row(children: [StatusBadge(issue.issueType), const SizedBox(width: 8), StatusBadge(issue.status)]),
              const SizedBox(height: 8),
              Text(issue.componentName ?? 'Không rõ linh kiện', style: AppText.title().copyWith(fontSize: 24)),
              if (issue.imageUrl != null) ...[
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Image.network(issue.imageUrl!, height: 220, fit: BoxFit.cover),
                ),
              ],
              const SectionCaption('Mô tả'),
              GroupedSection(children: [
                Padding(padding: const EdgeInsets.all(16), child: Text(issue.description, style: AppText.body())),
              ]),
              const SectionCaption('Chi tiết'),
              GroupedSection(
                children: [
                  if (issue.itemCode != null) ValueRow('Thiết bị', issue.itemCode!),
                  if (item?['serialNumber'] != null) ValueRow('Số serial', item!['serialNumber'] as String),
                  if (item != null)
                    ValueRow('Vị trí', [item['roomCode'], item['cabinetCode']].whereType<String>().join(' · ')),
                  ValueRow('Người ghi nhận', issue.reportedByName ?? '—'),
                  ValueRow('Thời gian', formatDateTime(issue.createdAt)),
                  if (borrow != null) ValueRow('Đơn mượn', '#${borrow['borrowRequestCode']}'),
                  if (borrow?['requesterFullName'] != null) ValueRow('Người mượn', borrow!['requesterFullName'] as String),
                  if (issue.resolvedByName != null) ValueRow('Người xử lý', issue.resolvedByName!),
                  if (issue.resolvedAt != null) ValueRow('Thời gian xử lý', formatDateTime(issue.resolvedAt)),
                ],
              ),
              if (canResolve && loanRequestId != null)
                const SectionFooter(
                  'Thiết bị vẫn đang được mượn. Hãy kiểm tra khi nhận lại: màn nhận trả sẽ ghi nhận '
                  'hư hỏng hoặc mất. Từ chối nếu báo cáo sai.',
                ),
              if (canCancel) ...[
                const SizedBox(height: 16),
                GroupedSection(children: [
                  GroupedRow(
                    title: 'Hủy báo cáo',
                    titleColor: AppColors.danger,
                    chevron: false,
                    onTap: () => _cancel(context, ref),
                  ),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Lab staff check a unit and record it broken, burnt or lost: find it by code to see who is borrowing it, then enter
/// its state. A student card photo lists the units that student is borrowing, to pick one instead of typing its code.
/// Recording is final; a lent unit can be swapped for another one of the lab.
class NewIssueReportScreen extends ConsumerStatefulWidget {
  const NewIssueReportScreen({super.key, this.code});

  /// Unit code already known (opened from a loan or a unit page).
  final String? code;

  @override
  ConsumerState<NewIssueReportScreen> createState() => _NewIssueReportScreenState();
}

class _NewIssueReportScreenState extends ConsumerState<NewIssueReportScreen> {
  late final _code = TextEditingController(text: widget.code);
  final _description = TextEditingController();
  String _type = 'Damaged';
  Json? _unit;
  XFile? _photo;
  bool _replace = false;
  bool _looking = false;

  /// Units lent under the loans of the scanned card, and the student code read from it.
  List<({BorrowRequest request, BorrowItem item})> _loanUnits = const [];
  String? _cardCode;

  /// The photo and the notes belong to this unit; another unit starts empty.
  String? _notedItemId;
  bool _saving = false;
  ApiException? _error;
  int _lookupId = 0;

  Json? get _borrow => _unit?['borrowContext'] as Json?;
  int get _freeUnits => _unit?['freeReplacementUnits'] as int? ?? 0;
  bool get _final => _unit?['confirmsImmediately'] == true;
  bool get _lost => _type == 'Lost';
  bool get _canReplace => _borrow != null && !_lost;
  bool get _wantsReplacement => _canReplace && _replace && _freeUnits > 0;

  @override
  void initState() {
    super.initState();
    if (widget.code != null) WidgetsBinding.instance.addPostFrameCallback((_) => _lookup());
  }

  @override
  void dispose() {
    _code.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _lookup() async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    final id = ++_lookupId;
    setState(() {
      _looking = true;
      _unit = null;
      _replace = false;
      _error = null;
    });
    try {
      final unit = await ref.read(apiProvider).get('/api/issue-reports/lookup', query: {'code': code}) as Json;
      if (!mounted || id != _lookupId) return;
      final itemId = (unit['item'] as Json)['componentItemId'] as String;
      setState(() {
        if (_notedItemId != itemId) {
          _photo = null;
          _description.clear();
          _type = 'Damaged';
        }
        _notedItemId = itemId;
        _unit = unit;
      });
    } on ApiException catch (e) {
      if (mounted && id == _lookupId) setState(() => _error = e);
    } finally {
      if (mounted && id == _lookupId) setState(() => _looking = false);
    }
  }

  /// Reads the student card, then lists the per-unit items still out in that student's (or team's) loans at this lab.
  Future<void> _scanCard() async {
    final id = ++_lookupId;
    setState(() {
      _looking = true;
      _unit = null;
      _error = null;
      _loanUnits = const [];
      _cardCode = null;
    });
    try {
      final code = await scanStudentCard(context, ref);
      if (code == null || !mounted || id != _lookupId) return;
      final api = ref.read(apiProvider);
      final pages = await Future.wait([
        for (final status in const ['Borrowing', 'Overdue'])
          api.getPaged(
            '/api/borrow-requests',
            BorrowRequest.new,
            query: {'status': status, 'search': code, 'pickupOnly': true},
            size: 100,
          ),
      ]);
      // The list has no items, so each loan is read in full.
      final loans = await Future.wait([
        for (final page in pages)
          for (final r in page.items)
            api.get('/api/borrow-requests/${r.id}').then((data) => BorrowRequest(data as Json)),
      ]);
      final units = [
        for (final r in loans)
          for (final i in r.items)
            if (i.status == 'Issued' && i.itemCode != null) (request: r, item: i),
      ];
      if (!mounted || id != _lookupId) return;
      setState(() {
        _cardCode = code;
        _loanUnits = units;
        _code.clear();
        if (units.isEmpty) _error = ApiException('$code không có thiết bị nào đang mượn tại lab này');
      });
    } on ApiException catch (e) {
      if (mounted && id == _lookupId) setState(() => _error = e);
    } finally {
      if (mounted && id == _lookupId) setState(() => _looking = false);
    }
  }

  Widget _loanUnitsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCaption('$_cardCode đang mượn'),
        GroupedSection(
          dividerIndent: 58,
          children: [
            for (final u in _loanUnits)
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
                title: u.item.componentName,
                subtitle: [
                  u.item.itemCode!,
                  if (u.item.serialNumber != null) 'Serial ${u.item.serialNumber}',
                  '#${u.request.requestCode}',
                  u.request.requesterName,
                ].join(' · '),
                onTap: () {
                  _code.text = u.item.itemCode!;
                  _lookup();
                },
              ),
          ],
        ),
        const SectionFooter('Chọn thiết bị cần ghi nhận, đối chiếu mã trên thiết bị.'),
      ],
    );
  }

  void _codeChanged() {
    _lookupId++;
    setState(() {
      _unit = null;
      _looking = false;
      _error = null;
    });
  }

  Future<void> _pick(ImageSource source) async {
    final file = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 85);
    if (file != null) setState(() => _photo = file);
  }

  Future<void> _submit() async {
    final unit = _unit;
    if (unit == null) return showMessage(context, 'Nhập mã thiết bị trước', error: true);
    if (_description.text.trim().isEmpty) return showMessage(context, 'Nhập kết quả kiểm tra', error: true);
    if (!_lost && _photo == null) return showMessage(context, 'Chụp ảnh thiết bị trước', error: true);

    final item = unit['item'] as Json;
    final replace = _wantsReplacement;
    if (_final) {
      final sure = await confirmAction(
        context,
        [
          '${item['itemCode']} sẽ chuyển sang ${_lost ? 'Mất' : 'Đã loại bỏ'} và không cho mượn được nữa.',
          if (_borrow != null) 'Dòng mượn trong đơn #${_borrow!['borrowRequestCode']} được đóng.',
          if (replace) 'Đơn có thêm một thiết bị thay thế chờ giao.',
          'Không hoàn tác được.',
        ].join('\n'),
        confirm: 'Ghi nhận',
        cancel: 'Quay lại',
      );
      if (!sure || !mounted) return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final form = FormData.fromMap({
        'componentItemId': item['componentItemId'],
        'issueType': _type,
        'description': _description.text.trim(),
        if (replace) 'replace': true,
        if (_photo != null) 'image': MultipartFile.fromBytes(await _photo!.readAsBytes(), filename: _photo!.name),
      });
      final created = await ref.read(apiProvider).post('/api/issue-reports', body: form) as Json;
      if (!mounted) return;
      if (created['status'] == 'Open') {
        showMessage(context, 'Đã gửi báo cáo, chờ nhân viên lab kiểm tra');
      } else if (!replace) {
        showMessage(context, 'Đã ghi nhận sự cố');
      } else if (created['replacementBorrowItemId'] != null) {
        showMessage(context, 'Đã ghi nhận sự cố, giờ hãy giao thiết bị thay thế trong đơn mượn');
      } else {
        showMessage(context, 'Đã ghi nhận sự cố, nhưng lab vừa hết thiết bị để đổi');
      }
      ref.invalidate(issuesProvider);
      closePage(context);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _unitSection(Json unit) {
    final item = unit['item'] as Json;
    final borrow = _borrow;
    return GroupedSection(children: [
      GroupedRow(
        leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
        title: item['componentName'] as String? ?? '',
        subtitle: [
          item['itemCode'] as String,
          if (item['serialNumber'] != null) 'Serial ${item['serialNumber']}',
          if (item['roomCode'] != null) '${item['roomCode']}',
          if (item['cabinetCode'] != null) 'Tủ ${item['cabinetCode']}',
        ].join(' · '),
        trailing: StatusBadge(item['status'] as String),
      ),
      if (borrow != null) ...[
        ValueRow('Người mượn',
            [borrow['requesterFullName'], borrow['requesterStudentCode']].whereType<String>().join(' · ')),
        ValueRow('Đơn mượn', '#${borrow['borrowRequestCode']}'),
        ValueRow('Ngày giao', formatDateTime(parseDate(borrow['issuedAt']))),
      ],
    ]);
  }

  List<Widget> _form() {
    return [
      const SectionCaption('Tình trạng'),
      CupertinoSlidingSegmentedControl<String>(
        groupValue: _type,
        onValueChanged: (v) {
          if (v != null) setState(() => _type = v);
        },
        children: const {
          'Damaged': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Hư hỏng')),
          'Burnt': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Cháy')),
          'Lost': Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Mất')),
        },
      ),
      SectionCaption(_lost ? 'Hoàn cảnh mất' : 'Kết quả kiểm tra'),
      TextField(
        controller: _description,
        maxLines: 4,
        maxLength: 1000,
        decoration: InputDecoration(
          hintText: _lost ? 'VD: Sinh viên báo mất khi di chuyển' : 'VD: Không nạp được code, chân D7 gãy',
          errorText: _error?.fieldError('description'),
        ),
      ),
      SectionCaption(_lost ? 'Ảnh (không bắt buộc)' : 'Ảnh thiết bị (bắt buộc)'),
      if (_photo == null)
        GroupedSection(
          dividerIndent: 58,
          children: [
            GroupedRow(
              leading: const SettingsIcon(CupertinoIcons.camera_fill, AppColors.primary),
              title: 'Chụp ảnh',
              titleColor: AppColors.primary,
              onTap: () => _pick(ImageSource.camera),
            ),
            GroupedRow(
              leading: const SettingsIcon(CupertinoIcons.photo_fill, AppColors.indigo),
              title: 'Chọn từ thư viện',
              titleColor: AppColors.primary,
              onTap: () => _pick(ImageSource.gallery),
            ),
          ],
        )
      else
        GroupedSection(children: [
          GroupedRow(
            leading: const SettingsIcon(CupertinoIcons.photo_fill, AppColors.success),
            title: _photo!.name,
            trailing: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(32, 32),
              onPressed: () => setState(() => _photo = null),
              child: const Icon(CupertinoIcons.xmark_circle_fill, color: Color(0xFFC7C7CC)),
            ),
          ),
        ]),
      if (_canReplace) ...[
        const SizedBox(height: 24),
        GroupedSection(children: [
          GroupedRow(
            title: 'Đổi thiết bị khác',
            subtitle: _freeUnits == 0 ? 'Lab không còn thiết bị để đổi' : 'Lab còn $_freeUnits thiết bị',
            trailing: CupertinoSwitch(
              value: _wantsReplacement,
              activeTrackColor: AppColors.success,
              onChanged: _freeUnits == 0 ? null : (v) => setState(() => _replace = v),
            ),
          ),
        ]),
      ],
      SectionFooter(
        _final
            ? 'Ghi nhận xong là hoàn tất, không cần xác nhận lại.'
            : 'Báo cáo sẽ chờ nhân viên lab kiểm tra và xác nhận.',
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final unit = _unit;
    final canScan = ref.watch(sessionProvider).user?.can(Permissions.borrowIssue) ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('Ghi nhận sự cố')),
      bottomNavigationBar: BottomActions([
        FilledButton(
          onPressed: _saving || unit == null ? null : _submit,
          child: Text(unit != null && !_final ? 'Gửi báo cáo' : 'Ghi nhận'),
        ),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(children: [
            Expanded(
              child: CupertinoSearchTextField(
                controller: _code,
                placeholder: 'Mã thiết bị hoặc số serial',
                style: AppText.body(),
                enabled: !_saving,
                onChanged: (_) => _codeChanged(),
                onSubmitted: (_) => _lookup(),
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.only(left: 12),
              onPressed: _saving || _looking ? null : _lookup,
              child: const Text('Kiểm tra'),
            ),
          ]),
          const SizedBox(height: 12),
          if (canScan && unit == null && !_looking) ...[
            GroupedSection(children: [
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.person_crop_rectangle_fill, AppColors.indigo),
                title: 'Quét thẻ sinh viên',
                subtitle: 'Hiện các thiết bị sinh viên đang mượn',
                titleColor: AppColors.primary,
                onTap: _scanCard,
              ),
            ]),
            if (_loanUnits.isNotEmpty) _loanUnitsSection(),
          ],
          if (_looking)
            const Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator(radius: 13))
          else if (unit != null) ...[
            _unitSection(unit),
            if (_loanUnits.length > 1)
              CupertinoButton(
                onPressed: _saving
                    ? null
                    : () {
                        _code.clear();
                        _codeChanged();
                      },
                child: const Text('Chọn thiết bị khác'),
              ),
            ..._form(),
          ] else if (_error == null && _loanUnits.isEmpty)
            SectionFooter('${canScan ? 'Hoặc nhập' : 'Nhập'} mã trên thiết bị để xem thông tin và người đang mượn.'),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!.errors.isEmpty ? _error!.message : _error!.errors.values.expand((e) => e).join('\n'),
              style: AppText.subhead(color: AppColors.danger),
            ),
          ],
        ],
      ),
    );
  }
}
