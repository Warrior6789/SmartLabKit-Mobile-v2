import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../notifications/notifications_screen.dart';
import 'inventory_widgets.dart';

const _statusFilters = {'All': null, 'In progress': 'InProgress', 'To approve': 'Submitted', 'Completed': 'Completed'};

/// Inventory managers only act on sent counts: no "in progress" tab, and no "all" that would mix them in.
const _reviewerFilters = {'To approve': 'Submitted', 'Completed': 'Completed'};

/// Same limit as the server (AuditConsumableCountRequestValidator.MaxQuantity).
const _maxCount = 1000000;

String _statusLabel(String status) => switch (status) {
      'InProgress' => 'In progress',
      'Submitted' => 'To approve',
      _ => status,
    };

/// Cabinet audits, first page; [PagedList] loads the rest on scroll.
final auditsProvider = FutureProvider.autoDispose.family<Paged<Json>, String?>((ref, status) {
  return _loadAudits(ref.watch(apiProvider), status, 1);
});

Future<Paged<Json>> _loadAudits(ApiClient api, String? status, int page) =>
    api.getPaged('/api/inventory-audits', (j) => j, query: {'status': status}, page: page, size: kPageSize);

/// Counts that need the user: inventory managers see the ones waiting for approval, lab staff the ones still counting.
final openAuditCountProvider = FutureProvider.autoDispose<int>((ref) async {
  final user = ref.watch(sessionProvider).user;
  final reviewer = user?.can(Permissions.inventoryAuditApprove) == true && user?.hasRole(Roles.labStaff) != true;
  final page = await ref
      .watch(apiProvider)
      .getPaged('/api/inventory-audits', (j) => j, query: {'status': reviewer ? 'Submitted' : 'InProgress'}, size: 1);
  return page.totalCount;
});

final auditDetailProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  return await ref.watch(apiProvider).get('/api/inventory-audits/$id') as Json;
});

/// Audits tab: cabinet audits, newest first. Lab staff see every count; inventory managers only the sent ones.
class AuditsScreen extends ConsumerStatefulWidget {
  const AuditsScreen({super.key});

  @override
  ConsumerState<AuditsScreen> createState() => _AuditsScreenState();
}

class _AuditsScreenState extends ConsumerState<AuditsScreen> {
  // Inventory managers open on the counts waiting for them; lab staff on every count.
  late final bool _reviewer = ref.read(sessionProvider).user?.can(Permissions.inventoryAuditApprove) == true &&
      ref.read(sessionProvider).user?.hasRole(Roles.labStaff) != true;
  late final Map<String, String?> _filters = _reviewer ? _reviewerFilters : _statusFilters;
  late String _filter = _reviewer ? 'To approve' : 'All';

  void _refresh() {
    ref.invalidate(auditsProvider);
    ref.invalidate(openAuditCountProvider);
  }

  @override
  Widget build(BuildContext context) {
    final status = _filters[_filter];
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4, right: 4),
              child: Row(children: [
                Expanded(
                  child: FilterBar(
                    labels: _filters.keys.toList(),
                    selected: _filter,
                    onSelected: (f) => setState(() => _filter = f),
                  ),
                ),
                const NotificationBell(),
              ]),
            ),
            Expanded(
              child: AsyncBody<Paged<Json>>(
                value: ref.watch(auditsProvider(status)),
                onRefresh: () async => _refresh(),
                builder: (page) => page.items.isEmpty
                    ? ListView(children: const [
                        SizedBox(height: 60),
                        EmptyView('Chưa có phiên kiểm kê.', icon: CupertinoIcons.checkmark_rectangle),
                      ])
                    : PagedList<Json>(
                        firstPage: page,
                        loadPage: (p) => _loadAudits(ref.read(apiProvider), status, p),
                        build: (items) => [
                          GroupedSection(
                            dividerIndent: 58,
                            children: [
                              for (final a in items)
                                GroupedRow(
                                  leading: SettingsIcon(
                                    CupertinoIcons.checkmark_rectangle_fill,
                                    a['status'] == 'InProgress' ? AppColors.warning : AppColors.success,
                                  ),
                                  title: locationLabel(a['roomCode'] as String?, a['cabinetCode'] as String?),
                                  subtitle: [
                                    formatDate(parseDate(a['auditDate'])),
                                    a['auditorName'] as String,
                                    if ((a['differenceCount'] as int) > 0) '${a['differenceCount']} chênh lệch',
                                  ].join(' · '),
                                  trailing: StatusBadge(_statusLabel(a['status'] as String)),
                                  onTap: () async {
                                    await context.push('/inventory/audits/${a['auditId']}');
                                    _refresh();
                                  },
                                ),
                            ],
                          ),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One audit: the count sheet while it is in progress, then the count waiting for approval, then the recorded differences.
class AuditDetailScreen extends ConsumerWidget {
  const AuditDetailScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(auditDetailProvider(id));
    final audit = value.value;
    return Scaffold(
      appBar: AppBar(title: Text(audit == null ? 'Kiểm kê' : locationLabel(audit['roomCode'] as String?, audit['cabinetCode'] as String?))),
      body: AsyncBody<Json>(
        value: value,
        onRefresh: () async => ref.invalidate(auditDetailProvider(id)),
        builder: (a) {
          final counts = ref.watch(sessionProvider).user?.hasRole(Roles.labStaff) == true;
          if (a['status'] == 'InProgress' && counts) return _CountSheet(key: ValueKey(id), audit: a);
          return _AuditResult(a);
        },
      ),
    );
  }
}

/// Count every consumable, tick off the units that are not in the cabinet and note extra units found there.
/// The count can be saved halfway (draft) and finished later or on another device, like on the web.
class _CountSheet extends ConsumerStatefulWidget {
  const _CountSheet({super.key, required this.audit});

  final Json audit;

  @override
  ConsumerState<_CountSheet> createState() => _CountSheetState();
}

class _CountSheetState extends ConsumerState<_CountSheet> {
  final _counts = <String, TextEditingController>{};

  /// Lines the auditor typed in. The others keep following the system number when stock changes during the audit.
  final _edited = <String>{};
  final _missing = <String>{};

  /// Units found in the cabinet that are not on the list: label code (may be empty) and a note.
  final _extras = <({String? itemCode, String? note})>[];
  late final _note = TextEditingController(text: widget.audit['note'] as String?);
  bool _busy = false;
  bool _unsaved = false;
  DateTime? _savedAt;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    final draft = widget.audit['draft'] as Json?;
    if (draft == null) return;
    for (final line in parseList(draft['lines'], (j) => j)) {
      final counted = line['countedQuantity'] as int?;
      final component = _consumables.where((c) => c['componentId'] == line['componentId']).firstOrNull;
      if (counted == null || component == null) continue;
      _counter(component).text = '$counted';
      _edited.add(line['componentId'] as String);
    }
    _missing.addAll([for (final id in draft['missingItemIds'] as List? ?? const []) id as String]);
    for (final e in parseList(draft['extras'], (j) => j)) {
      _extras.add((itemCode: e['itemCode'] as String?, note: e['note'] as String?));
    }
    _savedAt = parseDate(draft['savedAt']);
  }

  List<Json> get _extrasPayload => [for (final e in _extras) {'itemCode': e.itemCode, 'componentId': null, 'note': e.note}];

  Future<void> _saveDraft() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await ref.read(apiProvider).put('/api/inventory-audits/$_id/draft', body: {
        'lines': [
          for (final line in _consumables)
            if (_edited.contains(line['componentId']))
              {'componentId': line['componentId'], 'countedQuantity': int.tryParse(_counter(line).text)},
        ],
        'missingItemIds': _missing.toList(),
        'note': _note.text.trim(),
        'extras': _extrasPayload,
      });
      if (!mounted) return;
      setState(() {
        _unsaved = false;
        _savedAt = saved is Map ? parseDate(saved['savedAt']) ?? DateTime.now() : DateTime.now();
      });
      showMessage(context, 'Đã lưu tạm, đếm tiếp lúc khác được');
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addExtra() async {
    final code = await askText(
      context,
      title: 'Thiết bị thừa',
      label: 'Mã trên nhãn (bỏ trống nếu không có nhãn)',
      required: false,
      confirm: 'Tiếp',
    );
    if (code == null || !mounted) return;
    final note = await askText(context, title: 'Ghi chú', label: 'Thiết bị gì, tình trạng ra sao', required: code.isEmpty);
    if (note == null || !mounted) return;
    setState(() {
      _extras.add((itemCode: code.isEmpty ? null : code.toUpperCase(), note: note.isEmpty ? null : note));
      _unsaved = true;
    });
  }

  String get _id => widget.audit['auditId'] as String;
  List<Json> get _consumables => parseList(widget.audit['consumables'], (j) => j);
  List<Json> get _units => parseList(widget.audit['items'], (j) => j);

  TextEditingController _counter(Json line) => _counts.putIfAbsent(
        line['componentId'] as String,
        () => TextEditingController(text: '${line['systemQuantity']}'),
      );

  /// Typed lines whose count differs from the system. Lines nobody counted are left out, so a stock
  /// change made by someone else during the audit is not overwritten.
  List<({Json line, int counted})> get _changed => [
        for (final line in _consumables)
          if (_edited.contains(line['componentId']))
            if (int.tryParse(_counter(line).text) case final counted? when counted != line['systemQuantity'])
              (line: line, counted: counted),
      ];

  bool get _dirty => _unsaved;

  @override
  void didUpdateWidget(covariant _CountSheet old) {
    super.didUpdateWidget(old);
    for (final line in _consumables) {
      final id = line['componentId'] as String;
      if (!_edited.contains(id)) _counts[id]?.text = '${line['systemQuantity']}';
    }
  }

  @override
  void dispose() {
    for (final c in _counts.values) {
      c.dispose();
    }
    _note.dispose();
    super.dispose();
  }

  void _invalidate() {
    ref.invalidate(auditsProvider);
    ref.invalidate(openAuditCountProvider);
    ref.invalidate(auditDetailProvider(_id));
  }

  Future<void> _complete() async {
    final badCount = _consumables.any((l) {
      final n = int.tryParse(_counter(l).text);
      return n == null || n > _maxCount;
    });
    if (badCount) return setState(() => _error = ApiException('Nhập số đếm thực tế cho mọi vật tư'));

    final changed = _changed;
    final summary = changed.isEmpty && _missing.isEmpty && _extras.isEmpty
        ? 'Không có chênh lệch nào so với hệ thống.'
        : '${changed.length} vật tư lệch số, ${_missing.length} thiết bị không thấy, ${_extras.length} thiết bị thừa.';
    final sure = await confirmAction(
      context,
      'Gửi kết quả kiểm kê? $summary Tồn kho chỉ thay đổi sau khi quản lý kho duyệt.',
      confirm: 'Gửi',
    );
    if (!sure || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(apiProvider).post('/api/inventory-audits/$_id/submit', body: {
        'consumables': [
          for (final c in changed) {'componentId': c.line['componentId'], 'countedQuantity': c.counted},
        ],
        'missingItemIds': _missing.toList(),
        'note': _note.text.trim(),
        'extras': _extrasPayload,
      });
      if (!mounted) return;
      _unsaved = false;
      showMessage(context, 'Đã gửi kết quả, chờ quản lý kho duyệt');
      _invalidate();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    if (!await confirmAction(context, 'Hủy phiên kiểm kê này? Số đã đếm sẽ không được lưu.', confirm: 'Hủy phiên')) return;
    if (!mounted) return;
    setState(() => _busy = true);
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).delete('/api/inventory-audits/$_id');
    }, success: 'Đã hủy phiên kiểm kê');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      ref.invalidate(auditsProvider);
      ref.invalidate(openAuditCountProvider);
      closePage(context);
    }
  }

  Future<void> _leave() async {
    final leave = await confirmAction(context, 'Rời trang? Số đã đếm chưa được lưu.', confirm: 'Rời trang');
    if (leave && mounted) closePage(context);
  }

  @override
  Widget build(BuildContext context) {
    final consumables = _consumables;
    final units = _units;
    final nothing = consumables.isEmpty && units.isEmpty;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                Text(
                  '${widget.audit['cabinetName']} · bắt đầu ${formatDate(parseDate(widget.audit['auditDate']))} '
                  'bởi ${widget.audit['auditorName']}',
                  style: AppText.footnote(),
                ),
                if (nothing) const EmptyView('Tủ này không có gì để đếm.', icon: CupertinoIcons.tray),
                if (consumables.isNotEmpty) ...[
                  const SectionCaption('Vật tư tiêu hao'),
                  GroupedSection(children: [for (final l in consumables) _countRow(l)]),
                  const SectionFooter('Nhập số thực tế trong tủ. Tồn kho chỉ được chỉnh sau khi kết quả được duyệt.'),
                ],
                if (units.isNotEmpty) ...[
                  SectionCaption('Thiết bị (tìm thấy ${units.length - _missing.length}/${units.length})'),
                  GroupedSection(children: [for (final u in units) _unitRow(u)]),
                  const SectionFooter('Tắt thiết bị không có trong tủ. Thiết bị chỉ bị đánh dấu mất sau khi kết quả được duyệt.'),
                ],
                SectionCaption('Thiết bị thừa (${_extras.length})'),
                GroupedSection(
                  children: [
                    for (var i = 0; i < _extras.length; i++)
                      GroupedRow(
                        leading: const SettingsIcon(CupertinoIcons.plus_square_on_square, AppColors.warning),
                        title: _extras[i].itemCode ?? 'Không có nhãn',
                        subtitle: _extras[i].note,
                        chevron: false,
                        trailing: CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(32, 32),
                          onPressed: () => setState(() {
                            _extras.removeAt(i);
                            _unsaved = true;
                          }),
                          child: const Icon(CupertinoIcons.minus_circle_fill, color: AppColors.danger, size: 22),
                        ),
                      ),
                    GroupedRow(
                      leading: const SettingsIcon(CupertinoIcons.plus, AppColors.primary),
                      title: 'Thêm thiết bị thừa',
                      titleColor: AppColors.primary,
                      chevron: false,
                      onTap: _addExtra,
                    ),
                  ],
                ),
                const SectionFooter('Thiết bị có trong tủ mà không nằm trong danh sách. Quản lý kho xem và xử lý khi duyệt.'),
                LabeledField('Ghi chú', _note, hint: 'Không bắt buộc', maxLines: 2),
                if (_savedAt != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _unsaved ? 'Có thay đổi chưa lưu' : 'Đã lưu tạm lúc ${formatDateTime(_savedAt)}',
                      style: AppText.footnote(color: _unsaved ? AppColors.warning : AppColors.textMuted),
                    ),
                  ),
                ErrorBanner(_error),
              ],
            ),
          ),
          BottomActions([
            OutlinedButton(onPressed: _busy ? null : _saveDraft, child: const Text('Lưu tạm')),
            FilledButton(
              onPressed: _busy ? null : _complete,
              child: _busy ? const CupertinoActivityIndicator() : const Text('Gửi kết quả'),
            ),
            CupertinoButton(
              onPressed: _busy ? null : _cancel,
              child: Text('Hủy kiểm kê', style: AppText.body(color: AppColors.danger)),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _countRow(Json line) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(line['componentName'] as String, style: AppText.body()),
            Text('${line['componentCode']} · hệ thống ${line['systemQuantity']}', style: AppText.footnote()),
          ]),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 88,
          child: TextField(
            controller: _counter(line),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textAlign: TextAlign.right,
            style: AppText.body(),
            onChanged: (_) => setState(() {
              _edited.add(line['componentId'] as String);
              _unsaved = true;
            }),
          ),
        ),
      ]),
    );
  }

  Widget _unitRow(Json unit) {
    final id = unit['itemId'] as String;
    final found = !_missing.contains(id);
    return GroupedRow(
      title: '${unit['componentName']}',
      subtitle: [unit['itemCode'] as String, if (unit['serialNumber'] != null) 'Số sê-ri ${unit['serialNumber']}'].join(' · '),
      chevron: false,
      trailing: CupertinoSwitch(
        value: found,
        onChanged: (v) => setState(() {
          v ? _missing.remove(id) : _missing.add(id);
          _unsaved = true;
        }),
      ),
    );
  }
}

/// A submitted audit and what it found (the inventory manager approves it or asks for a recount),
/// or a completed audit and the stock changes it recorded. A count in progress is read-only here.
class _AuditResult extends ConsumerStatefulWidget {
  const _AuditResult(this.audit);

  final Json audit;

  @override
  ConsumerState<_AuditResult> createState() => _AuditResultState();
}

class _AuditResultState extends ConsumerState<_AuditResult> {
  bool _busy = false;

  Json get audit => widget.audit;

  Future<void> _review(String action, Map<String, dynamic> body, String success) async {
    setState(() => _busy = true);
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/inventory-audits/${audit['auditId']}/$action', body: body);
    }, success: success);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      ref.invalidate(auditsProvider);
      ref.invalidate(openAuditCountProvider);
      ref.invalidate(auditDetailProvider(audit['auditId'] as String));
    }
  }

  Future<void> _approve() async {
    final sure = await confirmAction(context,
        'Duyệt kết quả? Tồn kho sẽ được chỉnh theo số đếm, thiết bị không thấy chuyển sang thất lạc.', confirm: 'Duyệt');
    if (sure) await _review('approve', {'note': null}, 'Đã duyệt kiểm kê');
  }

  Future<void> _recount() async {
    final reason = await askText(context, title: 'Yêu cầu đếm lại', label: 'Lý do', confirm: 'Gửi');
    if (reason != null && reason.trim().isNotEmpty) await _review('recount', {'reason': reason.trim()}, 'Đã yêu cầu đếm lại');
  }

  /// What an extra unit's label says, like the web review.
  String _describeExtra(Json e) {
    switch (e['resolution']) {
      case 'OtherCabinet':
        return 'Thuộc tủ ${e['itemCabinetCode']} (${e['itemRoomCode']}), để nhầm tủ.';
      case 'Lost':
        return 'Đã báo thất lạc trước đây (tủ ${e['itemCabinetCode']}), nay tìm lại.';
      case 'Borrowed':
        return 'Còn ghi đang cho mượn trong đơn ${e['borrowRequestCode'] ?? ''}: sinh viên đã trả mà lab chưa nhận trả.';
      case 'InThisCabinet':
        return 'Đã thuộc tủ này.';
      case 'Retired':
        return 'Thiết bị đã ngừng dùng.';
      case 'Unknown':
        return 'Mã không có trong hệ thống: hàng chưa từng nhập kho.';
      default:
        return 'Không có nhãn: hàng chưa từng nhập kho.';
    }
  }

  /// Move a misplaced unit here, or bring a lost one back (here when this cabinet fits it, else to its own cabinet).
  Future<void> _resolveExtra(Json e) async {
    final fitsHere = e['sameLab'] == true && e['fitsThisCabinet'] == true;
    final lost = e['resolution'] == 'Lost';
    final body = <String, dynamic>{
      'componentId': e['componentId'],
      'fromCabinetId': e['itemCabinetId'],
      'fromStatus': lost ? 'Lost' : 'Available',
      'itemIds': [e['itemId']],
      if (lost) 'toStatus': 'Available',
      if (fitsHere) 'toCabinetId': audit['cabinetId'],
      'reason': lost ? 'Kiểm kê: tìm thấy lại thiết bị thất lạc' : 'Kiểm kê: thiết bị để nhầm tủ, chuyển về tủ đang để',
    };
    var done = 'Đã chuyển ${e['itemCode']} về tủ này';
    if (lost) done = fitsHere ? 'Đã khôi phục ${e['itemCode']} về tủ này' : 'Đã khôi phục ${e['itemCode']} về tủ ${e['itemCabinetCode']}, nhớ mang về tủ đó';
    setState(() => _busy = true);
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/component-items/move', body: body);
    }, success: done);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) ref.invalidate(auditDetailProvider(audit['auditId'] as String));
  }

  Widget? _extraAction(Json e, bool canResolve) {
    final resolution = e['resolution'];
    if (resolution == 'InThisCabinet') return Text('Đã xong', style: AppText.footnote(color: AppColors.success));
    if (!canResolve) return null;
    final fitsHere = e['sameLab'] == true && e['fitsThisCabinet'] == true;
    Widget button(String label, VoidCallback onTap) => CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 32),
          onPressed: _busy ? null : onTap,
          child: Text(label, style: AppText.subhead(color: AppColors.primary)),
        );
    if (resolution == 'OtherCabinet' && fitsHere) {
      // A plain move is the lab staff's; the inventory manager only sees who does it.
      final user = ref.read(sessionProvider).user;
      final movesUnits = user?.hasRole(Roles.admin) == true || user?.can(Permissions.borrowIssue) == true;
      if (!movesUnits) return Text('Nhân viên lab chuyển', style: AppText.footnote());
      return button('Chuyển về tủ này', () => _resolveExtra(e));
    }
    if (resolution == 'Lost') return button(fitsHere ? 'Khôi phục về tủ này' : 'Khôi phục', () => _resolveExtra(e));
    if (resolution == 'Borrowed' && e['borrowRequestId'] != null) {
      return button('Mở đơn', () => context.push('/staff/borrow/${e['borrowRequestId']}'));
    }
    return null;
  }

  /// The count waiting for approval, in the shape of the differences recorded later.
  List<Json> _submittedDifferences() => [
        for (final c in parseList(audit['submittedCounts'], (j) => j))
          if (c['difference'] != 0)
            {
              'componentName': c['componentName'],
              'componentCode': c['componentCode'],
              'quantityChange': c['difference'],
              'reason': 'hệ thống ${c['systemQuantity']}, đếm được ${c['countedQuantity']}',
            },
        for (final i in parseList(audit['missingItems'], (j) => j))
          {
            'componentName': i['componentName'],
            'componentCode': i['itemCode'],
            'serialNumber': i['serialNumber'],
            'quantityChange': -1,
            'reason': 'không thấy',
          },
      ];

  @override
  Widget build(BuildContext context) {
    final waiting = audit['status'] == 'Submitted';
    final counting = audit['status'] == 'InProgress';
    final canReview = waiting && ref.watch(sessionProvider).user?.can(Permissions.inventoryAuditApprove) == true;
    final differences = waiting ? _submittedDifferences() : parseList(audit['differences'], (j) => j);
    final note = audit['note'] as String?;
    final extras = parseList(audit['extras'], (j) => j);
    final canResolve = ref.watch(sessionProvider).user?.can(Permissions.componentManage) == true;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        GroupedSection(children: [
          ValueRow('Tủ', audit['cabinetName'] as String),
          ValueRow('Ngày', formatDate(parseDate(audit['auditDate']))),
          ValueRow('Người kiểm', audit['auditorName'] as String),
          ValueRow('Trạng thái', viLabel(_statusLabel(audit['status'] as String))),
          if (note != null && note.isNotEmpty) ValueRow('Ghi chú', note),
        ]),
        if (waiting) const SectionFooter('Chờ quản lý kho duyệt. Tồn kho chưa thay đổi.'),
        if (counting) const SectionFooter('Nhân viên lab đang kiểm tủ này. Kết quả hiện ở đây khi họ gửi.'),
        if (canReview) ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton(onPressed: _busy ? null : _recount, child: const Text('Yêu cầu đếm lại')),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: _busy ? null : _approve,
                child: _busy ? const CupertinoActivityIndicator() : const Text('Duyệt'),
              ),
            ),
          ]),
        ],
        SectionCaption('Chênh lệch (${differences.length})'),
        GroupedSection(
          children: [
            if (differences.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Mọi thứ khớp với hệ thống.', style: AppText.subhead()),
              ),
            for (final d in differences)
              GroupedRow(
                title: d['componentName'] as String,
                subtitle: [
                  d['componentCode'] as String,
                  if (d['serialNumber'] != null) 'S/N ${d['serialNumber']}',
                  if (d['reason'] != null) d['reason'] as String,
                ].join(' · '),
                trailing: Text(
                  (d['quantityChange'] as int) > 0 ? '+${d['quantityChange']}' : '−${(d['quantityChange'] as int).abs()}',
                  style: AppText.headline(color: (d['quantityChange'] as int) > 0 ? AppColors.success : AppColors.danger),
                ),
              ),
          ],
        ),
        if (extras.isNotEmpty) ...[
          SectionCaption('Thiết bị thừa (${extras.length})'),
          GroupedSection(
            children: [
              for (final e in extras)
                GroupedRow(
                  title: [e['itemCode'] ?? 'Không có nhãn', if (e['componentName'] != null) e['componentName']].join(' · '),
                  subtitle: [_describeExtra(e), if (e['note'] != null) e['note'] as String].join(' · '),
                  chevron: false,
                  trailing: _extraAction(e, canResolve),
                ),
            ],
          ),
          if (extras.any((e) => e['resolution'] == 'Unknown' || e['resolution'] == 'NoLabel'))
            const SectionFooter('Hàng chưa từng nhập kho: lập phiếu nhập kho trên web.'),
        ],
      ],
    );
  }
}
