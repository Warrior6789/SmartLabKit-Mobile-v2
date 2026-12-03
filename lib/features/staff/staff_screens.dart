import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../borrow/borrow_screens.dart';
import '../borrow/return_slip_screens.dart';
import '../components/components_screens.dart';
import '../notifications/notifications_screen.dart';
import 'staff_pickers.dart';

typedef StaffQuery = ({String? status, bool overdue, String search});

/// First page of the Lab Staff queue; [PagedList] loads the rest on scroll.
final staffQueueProvider = FutureProvider.autoDispose.family<Paged<BorrowRequest>, StaffQuery>((ref, q) {
  return _loadQueue(ref.watch(apiProvider), q, 1);
});

Future<Paged<BorrowRequest>> _loadQueue(ApiClient api, StaffQuery q, int page) {
  return api.getPaged(
    '/api/borrow-requests',
    BorrowRequest.new,
    query: {'status': q.status, 'overdue': q.overdue ? true : null, 'search': q.search, 'pickupOnly': true},
    page: page,
    size: kPageSize,
  );
}

/// Open requests matching the search that belong to another lab, so a student at the wrong lab is sent to the right one.
final otherLabsProvider = FutureProvider.autoDispose.family<List<Json>, String>((ref, search) {
  if (search.isEmpty) return Future.value(const <Json>[]);
  return ref.watch(apiProvider).getList('/api/borrow-requests/other-labs', (j) => j, query: {'search': search});
});

String _otherLabText(Json m) =>
    'Đơn ${m['requestCode']}${m['studentCode'] == null ? '' : ' của ${m['studentCode']}'} thuộc ${m['roomCode']} · '
    '${m['roomName']}. Hướng dẫn sinh viên qua ${m['roomCode']}.';

const _queueTabs = <String, ({String? status, bool overdue})>{
  'Pending': (status: 'Pending', overdue: false),
  'Approved': (status: 'Approved', overdue: false),
  'Ready': (status: 'Ready', overdue: false),
  'Borrowing': (status: 'Borrowing', overdue: false),
  'Overdue': (status: null, overdue: true),
  'Returned': (status: 'Returned', overdue: false),
  'All': (status: null, overdue: false),
};

/// Pseudo filter of the queue that lists the return slips instead of borrow requests.
const _slipsTab = 'Slips';

/// Queue tab names that differ from the shared status words: an Approved request waits for the lab to accept it.
const _queueTabNames = {'Pending': 'Chờ GV duyệt', 'Approved': 'Chờ lab xác nhận', _slipsTab: 'Phiếu trả'};

/// Filters that hold work for the staff, most pressing first. The queue opens on the first with a request.
const _autoTabs = ['Approved', 'Ready', 'Overdue'];

/// Light grey of unchecked / disabled icons (iOS separator grey).
const _muted = Color(0xFFC7C7CC);

/// Row that starts a step (take a photo, choose a cabinet...), with a colored icon.
class _StepRow extends StatelessWidget {
  const _StepRow(this.icon, this.color, this.title, {required this.onTap});

  final IconData icon;
  final Color color;
  final String title;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GroupedSection(
      children: [
        GroupedRow(
          leading: SettingsIcon(icon, color),
          title: title,
          titleColor: onTap == null ? AppColors.textMuted : AppColors.primary,
          onTap: onTap,
        ),
      ],
    );
  }
}

/// Requester of a borrow request as the first grouped row of a staff screen.
class _RequesterSection extends StatelessWidget {
  const _RequesterSection(this.r);

  final BorrowRequest r;

  @override
  Widget build(BuildContext context) {
    return GroupedSection(
      children: [
        GroupedRow(
          leading: Avatar(name: r.requesterName, radius: 20),
          title: r.requesterName,
          subtitle: ['#${r.requestCode}', r.studentCode, r.classCode].whereType<String>().join(' · '),
        ),
      ],
    );
  }
}

class StaffQueueScreen extends ConsumerStatefulWidget {
  const StaffQueueScreen({super.key});

  @override
  ConsumerState<StaffQueueScreen> createState() => _StaffQueueScreenState();
}

class _StaffQueueScreenState extends ConsumerState<StaffQueueScreen> {
  final _searchController = TextEditingController();
  String _tab = 'Ready';
  String _search = '';
  bool _scanning = false;

  /// Set once the opening filter is decided or the staff choose one, so new requests never move them.
  bool _tabChosen = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Fills the search with the code on the card and opens the first filter holding a request of that student.
  Future<void> _scanCard() async {
    setState(() => _scanning = true);
    try {
      await _findByCard();
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _findByCard() async {
    final code = await scanStudentCard(context, ref);
    if (code == null || !mounted) return;
    _searchController.text = code;
    setState(() => _search = code);
    final api = ref.read(apiProvider);
    try {
      for (final tab in const ['Overdue', 'Borrowing', 'Ready', 'Approved']) {
        final q = _queueTabs[tab]!;
        final page = await _loadQueue(api, (status: q.status, overdue: q.overdue, search: code), 1);
        if (!mounted) return;
        if (page.items.isNotEmpty) {
          setState(() {
            _tabChosen = true;
            _tab = tab;
          });
          return;
        }
      }
      final others = await ref.read(otherLabsProvider(code).future);
      if (!mounted) return;
      if (others.isNotEmpty) {
        showMessage(context, _otherLabText(others.first), error: true);
      } else {
        showMessage(context, 'Không có đơn đang xử lý của $code tại lab này');
      }
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_tabChosen) {
      final pages = [
        for (final tab in _autoTabs)
          ref.watch(staffQueueProvider((status: _queueTabs[tab]!.status, overdue: _queueTabs[tab]!.overdue, search: ''))),
      ];
      if (pages.every((p) => p.hasValue)) {
        _tabChosen = true;
        final first = pages.indexWhere((p) => p.requireValue.totalCount > 0);
        if (first >= 0) _tab = _autoTabs[first];
      }
    }
    final showSlips = _tab == _slipsTab;
    // A keyword searches every status: the request may sit in another filter than the one shown.
    final searching = _search.isNotEmpty;
    final t = _queueTabs[showSlips || searching ? 'All' : _tab]!;
    final query = (status: t.status, overdue: t.overdue, search: _search);
    final value = ref.watch(staffQueueProvider(query));
    // Waiting counts on the filters, so a request in another filter is not missed.
    int waiting(String tab) {
      final q = _queueTabs[tab]!;
      return ref.watch(staffQueueProvider((status: q.status, overdue: q.overdue, search: ''))).value?.totalCount ?? 0;
    }

    final slips = ref.watch(labReturnSlipsProvider).value;
    final counts = {
      for (final tab in const ['Approved', 'Ready', 'Overdue']) tab: waiting(tab),
      _slipsTab: slips == null ? 0 : slipsNeedingLab(slips),
    };
    String label(String tab) {
      final name = _queueTabNames[tab] ?? tab;
      return (counts[tab] ?? 0) > 0 ? '$name (${counts[tab]})' : name;
    }

    // "Phiếu trả" sits right after the ready requests: approving and receiving returns is daily work.
    final tabKeys = [..._queueTabs.keys.take(3), _slipsTab, ..._queueTabs.keys.skip(3)];
    final labels = tabKeys.map(label).toList();
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoSearchTextField(
                      controller: _searchController,
                      placeholder: 'Sinh viên, mã số hoặc mã đơn',
                      style: AppText.body(),
                      onSubmitted: (v) => setState(() => _search = v.trim()),
                      onSuffixTap: () {
                        _searchController.clear();
                        setState(() => _search = '');
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: 'Quét thẻ sinh viên',
                    onPressed: _scanning ? null : _scanCard,
                    icon: _scanning
                        ? const CupertinoActivityIndicator()
                        : const Icon(CupertinoIcons.camera_viewfinder, color: AppColors.primary),
                  ),
                  const NotificationBell(),
                ],
              ),
            ),
            FilterBar(
              labels: labels,
              selected: label(_tab),
              onSelected: (l) => setState(() {
                _tabChosen = true;
                _tab = tabKeys[labels.indexOf(l)];
              }),
            ),
            if (searching && !showSlips)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Kết quả cho "$_search" ở mọi trạng thái', style: AppText.footnote()),
                ),
              ),
            if (showSlips)
              Expanded(child: LabReturnSlipsList(search: _search))
            else
            Expanded(
              child: AsyncBody<Paged<BorrowRequest>>(
                value: value,
                onRefresh: () async => ref.invalidate(staffQueueProvider(query)),
                builder: (page) => page.items.isEmpty
                    ? ListView(
                        children: [
                          const SizedBox(height: 60),
                          const EmptyView('Không có đơn mượn', icon: CupertinoIcons.tray),
                          for (final m in ref.watch(otherLabsProvider(_search)).value ?? const <Json>[])
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                              child: SectionFooter(_otherLabText(m)),
                            ),
                        ],
                      )
                    : PagedList<BorrowRequest>(
                        firstPage: page,
                        loadPage: (p) => _loadQueue(ref.read(apiProvider), query, p),
                        build: (items) => [
                          GroupedSection(
                            dividerIndent: 58,
                            children: [
                              for (final r in items)
                                BorrowCard(
                                  r,
                                  showRequester: true,
                                  onTap: () => context.push('/staff/borrow/${r.id}'),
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

/// Lab Staff actions shown at the bottom of a borrow request.
List<Widget> staffBorrowActions(BuildContext context, WidgetRef ref, BorrowRequest r) {
  void refresh() => ref.invalidate(borrowDetailProvider(r.id));
  final pendingReplacements = r.items.where((i) => i.status == 'Pending' && r.isActiveLoan).toList();
  final openSlip = r.returnSlips.where((s) => s['status'] == 'Approved').firstOrNull ??
      r.returnSlips.where((s) => s['status'] == 'Pending').firstOrNull;

  /// True when the opened screen finished the request's step and the staff should go back to the queue.
  Future<void> open(Widget screen) async {
    final toQueue = await Navigator.of(context).push<bool>(CupertinoPageRoute<bool>(builder: (_) => screen));
    refresh();
    ref.invalidate(staffQueueProvider);
    if (toQueue == true && context.mounted) closePage(context);
  }

  Future<void> cancelReplacement(BorrowItem line) async {
    final reason = await askText(context, title: 'Hủy thay thế', label: 'Lý do');
    if (reason == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref
          .read(apiProvider)
          .post('/api/borrow-requests/${r.id}/replacements/cancel', body: {'borrowItemId': line.id, 'reason': reason});
    }, success: 'Đã huỷ thay thế');
    if (ok) refresh();
  }

  /// Day the student comes to take the goods: from today to the due date.
  Future<DateTime?> pickPickupDay() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(r.dueDate.year, r.dueDate.month, r.dueDate.day);
    final last = due.isBefore(today) ? DateTime(today.year + 1, today.month, today.day) : due;
    final current = r.status == 'Ready' ? r.borrowDate : null;
    final initial = current != null && !current.isBefore(today) && !current.isAfter(last) ? current : today;
    return pickDate(context, title: 'Ngày hẹn nhận', initial: initial, minimum: today, maximum: last);
  }

  String dayParam(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// The lab moves the pickup day of a request that is ready.
  Future<void> changePickupDay() async {
    final day = await pickPickupDay();
    if (day == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).put('/api/borrow-requests/${r.id}/pickup-date', body: {'pickupDate': dayParam(day)});
    }, success: 'Đã đổi ngày hẹn nhận');
    if (ok) refresh();
  }

  /// The goods were checked: the lab picks the day and the student is told to come.
  Future<void> labAccept() async {
    final day = await pickPickupDay();
    if (day == null || !context.mounted) return;
    if (!await confirmAction(
      context,
      'Đã kiểm tra đủ hàng? Sinh viên sẽ được báo đến nhận ngày ${formatDate(day)}.',
      confirm: 'Chấp nhận',
    )) {
      return;
    }
    if (!context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/borrow-requests/${r.id}/lab-accept', body: {'pickupDate': dayParam(day)});
    }, success: 'Đã chấp nhận đơn');
    if (!ok) return;
    refresh();
    ref.invalidate(staffQueueProvider);
    if (context.mounted) closePage(context);
  }

  Future<void> cancelRequest() async {
    final reason = await askText(context, title: r.status == 'Approved' ? 'Từ chối đơn' : 'Hủy đơn', label: 'Lý do gửi cho sinh viên');
    if (reason == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/borrow-requests/${r.id}/cancel', body: {'reason': reason});
    }, success: 'Đã huỷ đơn');
    if (!ok) return;
    refresh();
    ref.invalidate(staffQueueProvider);
    // A cancelled request has no more staff steps: back to the queue.
    if (context.mounted) closePage(context);
  }

  return [
    if (pendingReplacements.isNotEmpty) ...[
      const SectionCaption('Món thay thế cần giao'),
      GroupedSection(
        children: [
          for (final line in pendingReplacements)
            GroupedRow(
              leading: const SettingsIcon(CupertinoIcons.arrow_2_squarepath, AppColors.warning),
              title: line.componentName,
              subtitle: 'Sẵn sàng giao',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                    onPressed: () => cancelReplacement(line),
                    child: Text('Hủy', style: AppText.body(color: AppColors.danger)),
                  ),
                  CupertinoButton(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 32),
                    borderRadius: BorderRadius.circular(16),
                    color: AppColors.primary,
                    onPressed: () => open(IssueReplacementScreen(request: r, line: line)),
                    child: Text(
                      'Giao',
                      style: AppText.subhead(color: Colors.white).copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      const SizedBox(height: 16),
    ],
    if (r.status == 'Approved')
      FilledButton(onPressed: labAccept, child: const Text('Chấp nhận đơn')),
    if (r.status == 'Ready') ...[
      FilledButton(
        onPressed: r.beforePickupDay ? null : () => open(HandoverScreen(request: r)),
        child: const Text('Xác minh và bàn giao'),
      ),
      if (r.beforePickupDay)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Hẹn nhận ${formatDate(r.borrowDate!)}', textAlign: TextAlign.center, style: AppText.footnote()),
        ),
      CupertinoButton(onPressed: changePickupDay, child: const Text('Đổi ngày hẹn nhận')),
    ],
    // Goods come back only on the student's return slip: approve it first, then receive on it.
    if (r.isActiveLoan) ...[
      if (openSlip == null)
        const FilledButton(onPressed: null, child: Text('Chờ SV gửi phiếu trả'))
      else
        FilledButton(
          onPressed: () async {
            await context.push('/return-slips/${openSlip['returnSlipId']}');
            refresh();
          },
          child: Text(
            openSlip['status'] == 'Approved'
                ? 'Nhận trả theo phiếu ${openSlip['slipCode']}'
                : 'Duyệt phiếu trả ${openSlip['slipCode']}',
          ),
        ),
    ],
    if (r.canCancel) ...[
      const SizedBox(height: 4),
      CupertinoButton(
        onPressed: cancelRequest,
        child: Text(r.status == 'Approved' ? 'Từ chối đơn' : 'Hủy đơn', style: AppText.body(color: AppColors.danger)),
      ),
    ],
  ];
}

class StaffBorrowDetailScreen extends StatelessWidget {
  const StaffBorrowDetailScreen({super.key, required this.id});

  final String id;

  @override
  Widget build(BuildContext context) => BorrowDetailScreen(id: id, staffActions: staffBorrowActions);
}

/// Check the student card, pick the exact units and hand the whole request over.
class HandoverScreen extends ConsumerStatefulWidget {
  const HandoverScreen({super.key, required this.request});

  final BorrowRequest request;

  @override
  ConsumerState<HandoverScreen> createState() => _HandoverScreenState();
}

class _HandoverScreenState extends ConsumerState<HandoverScreen> {
  HandoverPhoto? _photo;
  final _override = TextEditingController();
  final _units = <String, List<Json>>{};
  bool _saving = false;

  BorrowRequest get r => widget.request;
  String get _roomId => r.json['roomId'] as String;

  @override
  void dispose() {
    _override.dispose();
    super.dispose();
  }

  Future<void> _takePhoto() async {
    final photo = await takeHandoverPhoto(context, ref, requestId: r.id, photoType: 'Issue');
    if (photo != null) setState(() => _photo = photo);
  }

  Future<void> _removePhoto() async {
    if (await removeHandoverPhoto(context, ref, requestId: r.id, photo: _photo!) && mounted) {
      setState(() => _photo = null);
    }
  }

  Future<void> _submit() async {
    final perUnit = r.items.where((i) => !i.isConsumable).toList();
    if (_photo == null) return showMessage(context, 'Chụp ảnh linh kiện cùng thẻ sinh viên trước', error: true);
    if (_photo!.aiResult != 'Match' && _override.text.trim().isEmpty) {
      return showMessage(context, 'AI chưa xác nhận thẻ, nhập lý do bỏ qua', error: true);
    }
    if (perUnit.any((i) => (_units[i.id]?.length ?? 0) != i.quantity)) {
      return showMessage(context, 'Chọn đủ thiết bị cho từng dòng', error: true);
    }
    setState(() => _saving = true);
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/borrow-requests/${r.id}/issue', body: {
        'photoId': _photo!.id,
        'overrideReason': _override.text.trim().isEmpty ? null : _override.text.trim(),
        'units': perUnit
            .map((i) => {'borrowItemId': i.id, 'itemIds': _units[i.id]!.map((u) => u['itemId']).toList()})
            .toList(),
      });
    }, success: 'Đã bàn giao linh kiện cho sinh viên');
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context, true);
  }

  Future<void> _pickUnits(BorrowItem item) async {
    final units = await pickUnits(context,
        componentId: item.componentId, componentName: item.componentName, roomId: _roomId, count: item.quantity);
    if (units != null) setState(() => _units[item.id] = units);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Bàn giao')),
      bottomNavigationBar: BottomActions([
        FilledButton(onPressed: _saving ? null : _submit, child: const Text('Giao linh kiện')),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _RequesterSection(r),
          const SectionCaption('1 · Ảnh linh kiện và thẻ sinh viên (AI kiểm tra)'),
          if (_photo == null)
            _StepRow(CupertinoIcons.person_crop_rectangle_fill, AppColors.indigo, 'Chụp linh kiện cùng thẻ sinh viên',
                onTap: _takePhoto)
          else ...[
            PhotoResultCard(_photo!, onRetake: _takePhoto, onRemove: _removePhoto),
            if (_photo!.aiResult != 'Match') ...[
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: _override,
                placeholder: 'Lý do bỏ qua (bắt buộc)',
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
              ),
            ],
          ],
          const SectionCaption('2 · Thiết bị'),
          GroupedSection(
            children: [
              for (final item in r.items)
                () {
                  final picked = _units[item.id] ?? [];
                  final done = item.isConsumable || picked.length == item.quantity;
                  return GroupedRow(
                    leading: Icon(
                      done ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
                      color: done ? AppColors.success : _muted,
                      size: 24,
                    ),
                    title: item.componentName,
                    subtitle: item.isConsumable
                        ? '${item.quantity} ${item.unit} · tự động trừ kho'
                        : picked.isEmpty
                            ? 'Chọn ${item.quantity} thiết bị'
                            : picked.map((u) => u['itemCode']).join(', '),
                    trailing: item.isConsumable
                        ? null
                        : Text(picked.isEmpty ? 'Chọn' : 'Đổi', style: AppText.body(color: AppColors.primary)),
                    onTap: item.isConsumable ? null : () => _pickUnits(item),
                  );
                }(),
            ],
          ),
          const SectionFooter('Chọn đúng thiết bị bàn giao. Vật tư tự động trừ kho.'),
        ],
      ),
    );
  }
}

/// Record a (possibly partial) return with a Return photo and the condition of each line.
class ReturnScreen extends ConsumerStatefulWidget {
  const ReturnScreen({super.key, required this.request, this.slipId, this.planned});

  final BorrowRequest request;

  /// The approved return slip the goods were brought for.
  final String? slipId;

  /// Quantity per line of that slip: only these lines are shown, already marked as returned.
  final Map<String, int>? planned;

  @override
  ConsumerState<ReturnScreen> createState() => _ReturnScreenState();
}

class _ReturnScreenState extends ConsumerState<ReturnScreen> {
  HandoverPhoto? _photo;

  /// Condition per per-unit line; '' = not returned now.
  final _conditions = <String, String>{};

  /// Own photo of each damaged line, kept in its issue report.
  final _damagePhotos = <String, HandoverPhoto>{};

  /// Returned quantity per consumable line; absent = not returned now.
  final _quantities = <String, int>{};
  Json? _cabinet;

  /// True once the staff picked [_cabinet] by hand, so a suggestion no longer replaces it.
  bool _cabinetChosen = false;
  List<({Json cabinet, bool holdsNow})> _suggestions = const [];

  /// The returned components [_suggestions] were requested for, sorted and joined.
  String _suggestedFor = '';
  bool _saving = false;

  /// True once the return is saved; until then, leaving the screen removes the photos taken here.
  bool _done = false;
  late final ApiClient _api;

  BorrowRequest get r => widget.request;
  List<BorrowItem> get _lines => r.items
      .where((i) => i.status == 'Issued' && (widget.planned == null || widget.planned!.containsKey(i.id)))
      .toList();

  @override
  void initState() {
    super.initState();
    _api = ref.read(apiProvider);
    final planned = widget.planned;
    if (planned == null) return;
    for (final item in _lines) {
      if (item.isConsumable) {
        _quantities[item.id] = planned[item.id]!;
      } else {
        _conditions[item.id] = 'Good';
      }
    }
    _refreshSuggestions();
  }

  String get _returningKey {
    final ids = {
      for (final item in _lines)
        if (item.isConsumable && (_quantities[item.id] ?? 0) > 0) item.componentId,
    };
    return (ids.toList()..sort()).join(',');
  }

  void _setQuantity(String itemId, int? quantity) {
    setState(() {
      if (quantity == null) {
        _quantities.remove(itemId);
      } else {
        _quantities[itemId] = quantity;
      }
    });
    _refreshSuggestions();
  }

  /// Keeps the cabinet suggestion in step with the components being returned.
  Future<void> _refreshSuggestions() async {
    final key = _returningKey;
    if (key == _suggestedFor) return;
    _suggestedFor = key;

    var found = const <({Json cabinet, bool holdsNow})>[];
    if (key.isNotEmpty) {
      try {
        found = await suggestConsumableCabinets(ref, r.json['roomId'] as String, key.split(','));
      } on Object {
        // Only a hint: without it the staff still picks the cabinet by hand.
        if (key == _suggestedFor) _suggestedFor = '';
        return;
      }
    }
    if (!mounted || key != _suggestedFor) return;
    setState(() {
      _suggestions = found;
      if (!_cabinetChosen) _cabinet = found.isEmpty ? null : found.first.cabinet;
    });
  }

  @override
  void dispose() {
    if (!_done) {
      _dropPhoto(_photo);
      _damagePhotos.values.forEach(_dropPhoto);
    }
    super.dispose();
  }

  /// Removes a photo that was not used, without asking or showing errors.
  void _dropPhoto(HandoverPhoto? photo) {
    if (photo == null) return;
    _api.delete('/api/borrow-requests/${r.id}/photos/${photo.id}').catchError((_) => null);
  }

  Future<void> _takePhoto() async {
    final photo = await takeHandoverPhoto(context, ref, requestId: r.id, photoType: 'Return', returnSlipId: widget.slipId);
    if (photo == null || !mounted) return;
    _dropPhoto(_photo);
    setState(() => _photo = photo);
  }

  Future<void> _removePhoto() async {
    if (await removeHandoverPhoto(context, ref, requestId: r.id, photo: _photo!) && mounted) {
      setState(() => _photo = null);
    }
  }

  Future<void> _takeDamagePhoto(BorrowItem item) async {
    final photo = await takeHandoverPhoto(context, ref, requestId: r.id, photoType: 'Return', skipAi: true);
    if (photo == null || !mounted) return;
    _dropPhoto(_damagePhotos[item.id]);
    setState(() => _damagePhotos[item.id] = photo);
  }

  Future<void> _submit() async {
    if (_photo == null) return showMessage(context, 'Chụp ảnh linh kiện trả trước', error: true);
    final lines = <Json>[];
    for (final item in _lines) {
      if (item.isConsumable) {
        if (_quantities.containsKey(item.id)) {
          lines.add({'borrowItemId': item.id, 'returnedQuantity': _quantities[item.id]});
        }
      } else if ((_conditions[item.id] ?? '').isNotEmpty) {
        final damaged = _conditions[item.id] == 'Damaged';
        if (damaged && !_damagePhotos.containsKey(item.id)) {
          return showMessage(context, 'Chụp ảnh ${item.componentName} bị hỏng trước', error: true);
        }
        lines.add({
          'borrowItemId': item.id,
          'condition': _conditions[item.id],
          if (damaged) 'damagePhotoId': _damagePhotos[item.id]!.id,
        });
      }
    }
    if (lines.isEmpty) return showMessage(context, 'Chọn ít nhất một dòng được trả', error: true);
    final returnsConsumable = lines.any((l) => (l['returnedQuantity'] as int? ?? 0) > 0);
    if (returnsConsumable && _cabinet == null) {
      return showMessage(context, 'Chọn tủ để cất vật tư tiêu hao trả lại', error: true);
    }
    // A consumable line closes on its first return, so a short count cannot be topped up later.
    final shortfalls = [
      for (final item in _lines)
        if (item.isConsumable && _quantities.containsKey(item.id) && _quantities[item.id]! < item.quantity)
          '${item.componentName}: trả ${_quantities[item.id]}/${item.quantity}, '
              '${item.quantity - _quantities[item.id]!} ${item.unit} còn lại tính là đã dùng.',
    ];
    if (shortfalls.isNotEmpty) {
      final sure = await confirmAction(
        context,
        '${shortfalls.join('\n')}\n\nSau khi xác nhận sẽ không trả bù được.',
        confirm: 'Vẫn xác nhận',
        cancel: 'Quay lại',
      );
      if (!sure || !mounted) return;
    }
    setState(() => _saving = true);
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/borrow-requests/${r.id}/return', body: {
        'photoId': _photo!.id,
        'cabinetId': _cabinet?['cabinetId'],
        if (widget.slipId != null) 'returnSlipId': widget.slipId,
        'lines': lines,
      });
    }, success: 'Đã ghi nhận trả linh kiện');
    if (ok) {
      _done = true;
      for (final item in _lines) {
        if (!item.isConsumable && _conditions[item.id] != 'Damaged') _dropPhoto(_damagePhotos[item.id]);
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context);
  }

  Widget _line(BorrowItem item) {
    final details = [
      if (item.itemCode != null) 'Thiết bị ${item.itemCode}',
      if (item.serialNumber != null) 'Số sê-ri ${item.serialNumber}',
      if (item.isConsumable) 'Đã giao ${item.quantity} ${item.unit}',
      // Each unit goes back to the cabinet it came from; a damaged or lost one is not shelved.
      if (!item.isConsumable && item.cabinetCode != null)
        ['Damaged', 'Lost'].contains(_conditions[item.id]) ? 'Không cất lại' : 'Trả về tủ ${item.cabinetCode}',
    ].join(' · ');
    final returned = _quantities.containsKey(item.id);
    final qty = _quantities[item.id] ?? 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(item.componentName, style: AppText.body()),
          if (details.isNotEmpty) Text(details, style: AppText.footnote()),
          const SizedBox(height: 10),
          if (item.isConsumable)
            Row(
              children: [
                Text('Đã trả', style: AppText.subhead(color: AppColors.label)),
                const SizedBox(width: 8),
                CupertinoSwitch(
                  value: returned,
                  activeTrackColor: AppColors.success,
                  onChanged: (v) => _setQuantity(item.id, v ? item.quantity : null),
                ),
                const Spacer(),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(36, 36),
                  onPressed: returned && qty > 0 ? () => _setQuantity(item.id, qty - 1) : null,
                  child: const Icon(CupertinoIcons.minus_circle, size: 26),
                ),
                SizedBox(
                  width: 32,
                  child: Text('$qty', textAlign: TextAlign.center, style: AppText.headline()),
                ),
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(36, 36),
                  onPressed: returned && qty < item.quantity ? () => _setQuantity(item.id, qty + 1) : null,
                  child: const Icon(CupertinoIcons.plus_circle, size: 26),
                ),
              ],
            )
          else
            CupertinoSlidingSegmentedControl<String>(
              groupValue: _conditions[item.id] ?? '',
              onValueChanged: (v) => setState(() => _conditions[item.id] = v ?? ''),
              children: const {
                '': Text('Chưa trả'),
                'Good': Text('Tốt'),
                'Damaged': Text('Hư hỏng'),
                'Lost': Text('Mất'),
              },
            ),
          if (!item.isConsumable && _conditions[item.id] == 'Damaged')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                if (_damagePhotos[item.id] != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      _damagePhotos[item.id]!.photoUrl,
                      width: 64,
                      height: 64,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.square(dimension: 64, child: Icon(CupertinoIcons.photo)),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 36),
                  onPressed: _saving ? null : () => _takeDamagePhoto(item),
                  child: Text(
                    _damagePhotos[item.id] == null ? 'Chụp ảnh hỏng (bắt buộc)' : 'Chụp lại',
                    style: AppText.subhead(color: AppColors.danger),
                  ),
                ),
              ]),
            ),
          if (item.isConsumable && returned && qty < item.quantity)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Còn ${item.quantity - qty} ${item.unit} sẽ tính là đã dùng, không trả bù được.',
                style: AppText.footnote(color: AppColors.danger),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Kiểm tra nhận trả')),
      bottomNavigationBar: BottomActions([
        FilledButton(onPressed: _saving ? null : _submit, child: const Text('Xác nhận nhận trả')),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _RequesterSection(r),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text('Mượn và trả tại ${r.labLabel}', style: AppText.footnote()),
          ),
          const SectionCaption('Ảnh nhận trả'),
          if (_photo == null)
            _StepRow(CupertinoIcons.camera_fill, AppColors.primary, 'Chụp đồ đã trả', onTap: _takePhoto)
          else
            PhotoResultCard(_photo!, onRetake: _takePhoto, onRemove: _removePhoto),
          const SectionCaption('Tình trạng từng món'),
          if (_lines.isEmpty)
            GroupedSection(children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Đơn này không còn món nào đang mượn.', style: AppText.subhead()),
              ),
            ])
          else
            GroupedSection(children: [for (final item in _lines) _line(item)]),
          const SectionFooter(
            'Thiết bị hỏng sẽ bị loại bỏ, thiết bị mất được đánh dấu mất. Vật tư đã bật "Đã trả" mà thiếu thì phần thiếu tính là đã dùng.',
          ),
          if (_quantities.values.any((q) => q > 0)) ...[
            const SectionCaption('Tủ cất vật tư trả về'),
            GroupedSection(
              children: [
                GroupedRow(
                  leading: const SettingsIcon(CupertinoIcons.archivebox_fill, AppColors.warning),
                  title: _cabinet == null
                      ? 'Chọn tủ'
                      : '${_cabinet!['cabinetCode']} – ${_cabinet!['cabinetName']}',
                  onTap: () async {
                    final c = await pickCabinet(
                      context,
                      r.json['roomId'] as String,
                      hints: {
                        for (final s in _suggestions)
                          s.cabinet['cabinetId'] as String: s.holdsNow
                              ? 'Đang chứa vật tư này'
                              : 'Từng chứa vật tư này',
                      },
                    );
                    if (c != null) {
                      setState(() {
                        _cabinet = c;
                        _cabinetChosen = true;
                      });
                    }
                  },
                ),
              ],
            ),
            if (_cabinet != null && !_cabinetChosen)
              const SectionFooter('Gợi ý theo nơi đang cất vật tư này trong lab. Bấm để đổi tủ khác.'),
          ],
        ],
      ),
    );
  }
}

class IssueReplacementScreen extends ConsumerStatefulWidget {
  const IssueReplacementScreen({super.key, required this.request, required this.line});

  final BorrowRequest request;
  final BorrowItem line;

  @override
  ConsumerState<IssueReplacementScreen> createState() => _IssueReplacementScreenState();
}

class _IssueReplacementScreenState extends ConsumerState<IssueReplacementScreen> {
  HandoverPhoto? _photo;
  Json? _unit;
  final _override = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _override.dispose();
    super.dispose();
  }

  Future<void> _takePhoto() async {
    final p = await takeHandoverPhoto(context, ref, requestId: widget.request.id, photoType: 'Issue');
    if (p != null) setState(() => _photo = p);
  }

  Future<void> _removePhoto() async {
    if (await removeHandoverPhoto(context, ref, requestId: widget.request.id, photo: _photo!) && mounted) {
      setState(() => _photo = null);
    }
  }

  Future<void> _submit() async {
    if (_photo == null || _unit == null) return;
    if (_photo!.aiResult != 'Match' && _override.text.trim().isEmpty) {
      return showMessage(context, 'AI chưa xác nhận thẻ, nhập lý do bỏ qua', error: true);
    }
    setState(() => _saving = true);
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/borrow-requests/${widget.request.id}/replacements/issue', body: {
        'borrowItemId': widget.line.id,
        'itemId': _unit!['itemId'],
        'photoId': _photo!.id,
        'overrideReason': _override.text.trim().isEmpty ? null : _override.text.trim(),
      });
    }, success: 'Đã phát thiết bị thay thế');
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Giao món thay thế')),
      bottomNavigationBar: BottomActions([
        FilledButton(
          onPressed: _saving || _photo == null || _unit == null ? null : _submit,
          child: const Text('Giao món thay thế'),
        ),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(widget.line.componentName, style: AppText.title()),
          Text('#${widget.request.requestCode} · ${widget.request.requesterName}', style: AppText.subhead()),
          const SectionCaption('Ảnh linh kiện và thẻ sinh viên (AI kiểm tra)'),
          if (_photo == null)
            _StepRow(CupertinoIcons.person_crop_rectangle_fill, AppColors.indigo, 'Chụp linh kiện cùng thẻ sinh viên',
                onTap: _takePhoto)
          else ...[
            PhotoResultCard(_photo!, onRetake: _takePhoto, onRemove: _removePhoto),
            if (_photo!.aiResult != 'Match') ...[
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: _override,
                placeholder: 'Lý do bỏ qua (bắt buộc)',
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
              ),
            ],
          ],
          const SectionCaption('Thiết bị thay thế'),
          GroupedSection(
            children: [
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
                title: _unit == null ? 'Chọn thiết bị' : _unit!['itemCode'] as String,
                subtitle: _unit?['serialNumber'] == null ? null : 'Số sê-ri ${_unit!['serialNumber']}',
                onTap: () async {
                  final units = await pickUnits(context,
                      componentId: widget.line.componentId,
                      componentName: widget.line.componentName,
                      roomId: widget.request.json['roomId'] as String,
                      count: 1);
                  if (units != null) setState(() => _unit = units.first);
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Lab Staff "Lookup" tab: the component catalog (grid or list, with stock) or a unit search by code / serial,
/// switched at the top. Both stay alive, so switching back keeps the search and scroll position.
class StaffLookupScreen extends StatefulWidget {
  const StaffLookupScreen({super.key});

  @override
  State<StaffLookupScreen> createState() => _StaffLookupScreenState();
}

class _StaffLookupScreenState extends State<StaffLookupScreen> {
  /// 0 = components, 1 = units.
  int _view = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: SizedBox(
                width: double.infinity,
                child: CupertinoSlidingSegmentedControl<int>(
                  groupValue: _view,
                  children: const {
                    0: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Linh kiện')),
                    1: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Thiết bị')),
                  },
                  onValueChanged: (v) => setState(() => _view = v ?? 0),
                ),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _view,
                children: const [ComponentCatalogScreen(), UnitLookupScreen()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Find a unit by code / serial, see where it is, move it to another cabinet or retire it.
class UnitLookupScreen extends ConsumerStatefulWidget {
  const UnitLookupScreen({super.key});

  @override
  ConsumerState<UnitLookupScreen> createState() => _UnitLookupScreenState();
}

class _UnitLookupScreenState extends ConsumerState<UnitLookupScreen> {
  final _search = TextEditingController();
  Future<Paged<Json>>? _result;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _find() {
    final q = _search.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _result = ref.read(apiProvider).getPaged('/api/component-items', (j) => j, query: {'search': q}, size: 30);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Lab Staff tab: no title, search + bell on one row. Opened from Inventory Home: a page with a back button.
    final pushed = context.canPop();
    return Scaffold(
      appBar: pushed ? AppBar(title: const Text('Tra cứu thiết bị')) : null,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(16, 8, pushed ? 16 : 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: CupertinoSearchTextField(
                      controller: _search,
                      placeholder: 'Mã thiết bị hoặc số sê-ri',
                      style: AppText.body(),
                      onSubmitted: (_) => _find(),
                      onSuffixTap: () => setState(() {
                        _search.clear();
                        _result = null;
                      }),
                    ),
                  ),
                  if (!pushed) const NotificationBell(),
                ],
              ),
            ),
            Expanded(child: _results()),
          ],
        ),
      ),
    );
  }

  Widget _results() {
    return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (_result != null)
              FutureBuilder<Paged<Json>>(
                future: _result,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(40),
                      child: CupertinoActivityIndicator(radius: 13),
                    );
                  }
                  if (snap.hasError) return ErrorView(snap.error!);
                  final items = snap.data!.items;
                  if (items.isEmpty) return const EmptyView('Không tìm thấy thiết bị', icon: CupertinoIcons.search);
                  return GroupedSection(
                    dividerIndent: 58,
                    children: [
                      for (final u in items)
                        GroupedRow(
                          leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
                          title: '${u['itemCode']} · ${u['componentName']}',
                          subtitle: [
                            if (u['serialNumber'] != null) 'SN ${u['serialNumber']}',
                            'Tủ ${u['cabinetCode']}',
                          ].join(' · '),
                          trailing: StatusBadge(u['status'] as String),
                          onTap: () async {
                            await context.push('/staff/units/${u['itemId']}');
                            _find();
                          },
                        ),
                    ],
                  );
                },
              )
            else ...[
              const SizedBox(height: 60),
              const EmptyView('Nhập mã thiết bị hoặc số sê-ri để tra cứu', icon: CupertinoIcons.qrcode_viewfinder),
            ],
          ],
        );
  }
}

final unitProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  return await ref.watch(apiProvider).get('/api/component-items/$id') as Json;
});

/// Ids of the cabinets of the labs the signed-in staff is assigned to.
final myCabinetIdsProvider = FutureProvider.autoDispose<Set<String>>((ref) async {
  final api = ref.watch(apiProvider);
  final rooms = await api.getList('/api/lab-rooms', (j) => j);
  final cabinets = await Future.wait([
    for (final r in rooms)
      if (r['isMine'] == true) ref.watch(roomCabinetsProvider(r['roomId'] as String).future),
  ]);
  return {
    for (final list in cabinets)
      for (final c in list) c['cabinetId'] as String,
  };
});

class UnitDetailScreen extends ConsumerWidget {
  const UnitDetailScreen({super.key, required this.id});

  final String id;

  // Goods never leave their lab, only the cabinet changes.
  Future<void> _move(BuildContext context, WidgetRef ref, Json u) async {
    final current = await ref.read(apiProvider).get('/api/cabinets/${u['cabinetId']}') as Json;
    if (!context.mounted) return;
    final cabinet = await pickCabinet(context, current['roomId'] as String, title: 'Chuyển đến tủ');
    if (cabinet == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/component-items/move', body: {
        'componentId': u['componentId'],
        'fromCabinetId': u['cabinetId'],
        'fromStatus': u['status'],
        'itemIds': [u['itemId']],
        'toCabinetId': cabinet['cabinetId'],
      });
    }, success: 'Đã chuyển thiết bị sang tủ ${cabinet['cabinetCode']}');
    if (ok) ref.invalidate(unitProvider(id));
  }

  Future<void> _retire(BuildContext context, WidgetRef ref) async {
    final reason = await askText(context, title: 'Thanh lý thiết bị', label: 'Lý do (cũ, hết hạn dùng, nhập nhầm)');
    if (reason == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/component-items/$id/retire', body: {'status': 'Retired', 'reason': reason});
    }, success: 'Đã thanh lý thiết bị');
    if (ok) ref.invalidate(unitProvider(id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    final isStaff = user.hasRole(Roles.labStaff);
    final myCabinetIds = isStaff ? ref.watch(myCabinetIdsProvider).value : const <String>{};
    return Scaffold(
      appBar: AppBar(title: const Text('Thiết bị')),
      body: AsyncBody<Json>(
        value: ref.watch(unitProvider(id)),
        onRefresh: () async => ref.invalidate(unitProvider(id)),
        builder: (u) {
          final canManage = user.can('COMPONENT_MANAGE');
          final available = u['status'] == 'Available';
          final enabled = canManage && available;
          final ownLab = myCabinetIds?.contains(u['cabinetId']) ?? false;
          // Moving between cabinets is for the staff of the lab that holds it (or an Admin), not the inventory manager.
          final canMove = (user.hasRole(Roles.admin) || (ownLab && user.can('BORROW_ISSUE'))) && available;
          final canReport = isStaff && ownLab && (available || u['status'] == 'Borrowed');
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Row(children: [
                Expanded(child: Text(u['componentName'] as String, style: AppText.largeTitle().copyWith(fontSize: 24))),
                StatusBadge(u['status'] as String),
              ]),
              Text(u['componentCode'] as String, style: AppText.subhead()),
              const SectionCaption('Chi tiết'),
              GroupedSection(
                children: [
                  ValueRow('Mã thiết bị', u['itemCode'] as String),
                  if (u['serialNumber'] != null) ValueRow('Số serial', u['serialNumber'] as String),
                  ValueRow('Tủ', u['cabinetCode'] as String),
                  if (u['hardwareVersion'] != null) ValueRow('Phiên bản phần cứng', u['hardwareVersion'] as String),
                  if (u['condition'] != null) ValueRow('Tình trạng', u['condition'] as String),
                  if (u['warrantyExpiresAt'] != null)
                    ValueRow('Bảo hành đến', formatDate(parseDate(u['warrantyExpiresAt']))),
                  ValueRow('Ngày nhập', formatDate(parseDate(u['importedAt']))),
                  if (u['note'] != null) ValueRow('Ghi chú', u['note'] as String),
                ],
              ),
              const SectionCaption('Thao tác'),
              GroupedSection(
                dividerIndent: 58,
                children: [
                  GroupedRow(
                    leading: SettingsIcon(CupertinoIcons.arrow_up_arrow_down, canMove ? AppColors.primary : _muted),
                    title: 'Chuyển sang tủ khác',
                    titleColor: canMove ? null : AppColors.textMuted,
                    onTap: canMove ? () => _move(context, ref, u) : null,
                  ),
                  if (canReport)
                    GroupedRow(
                      leading: const SettingsIcon(CupertinoIcons.exclamationmark_triangle_fill, AppColors.warning),
                      title: 'Ghi nhận hỏng, cháy hoặc mất',
                      onTap: () async {
                        await context.push('/issues/new', extra: u['itemCode']);
                        ref.invalidate(unitProvider(id));
                      },
                    ),
                  GroupedRow(
                    leading: SettingsIcon(CupertinoIcons.trash_fill, enabled ? AppColors.danger : _muted),
                    title: 'Thanh lý thiết bị cũ',
                    titleColor: enabled ? AppColors.danger : AppColors.textMuted,
                    onTap: enabled ? () => _retire(context, ref) : null,
                  ),
                ],
              ),
              if (!available)
                const SectionFooter('Chỉ chuyển hoặc thanh lý được thiết bị đang sẵn có.')
              else if (!canManage && isStaff && myCabinetIds != null && !ownLab)
                const SectionFooter('Thiết bị thuộc lab khác, bạn chỉ xem được.')
              else if (!canManage)
                const SectionFooter('Chuyển được giữa các tủ trong lab này. Việc khác cần quản lý kho.')
              else if (!canMove)
                const SectionFooter('Chuyển tủ do nhân viên phụ trách lab chứa tủ làm.'),
            ],
          );
        },
      ),
    );
  }
}
