import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../borrow/borrow_screens.dart';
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

final transfersProvider = FutureProvider.autoDispose<Paged<Json>>((ref) {
  return ref.watch(apiProvider).getPaged('/api/borrow-requests/transfers', (j) => j, size: 100);
});

const _queueTabs = <String, ({String? status, bool overdue})>{
  'Pending': (status: 'Pending', overdue: false),
  'Approved': (status: 'Approved', overdue: false),
  'Ready': (status: 'Ready', overdue: false),
  'Borrowing': (status: 'Borrowing', overdue: false),
  'Overdue': (status: null, overdue: true),
  'Returned': (status: 'Returned', overdue: false),
  'All': (status: null, overdue: false),
};

/// Queue tab names that differ from the shared status words: an Approved request waits for the lab to accept it.
const _queueTabNames = {'Approved': 'Chờ lab nhận'};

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
      showMessage(context, 'Không có đơn đang xử lý của $code tại lab này');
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
    final t = _queueTabs[_tab]!;
    final query = (status: t.status, overdue: t.overdue, search: _search);
    final value = ref.watch(staffQueueProvider(query));
    // Waiting counts on the filters, so a request in another filter is not missed.
    int waiting(String tab) {
      final q = _queueTabs[tab]!;
      return ref.watch(staffQueueProvider((status: q.status, overdue: q.overdue, search: ''))).value?.totalCount ?? 0;
    }

    final counts = {
      for (final tab in const ['Approved', 'Ready', 'Overdue']) tab: waiting(tab),
    };
    String label(String tab) {
      final name = _queueTabNames[tab] ?? tab;
      return (counts[tab] ?? 0) > 0 ? '$name (${counts[tab]})' : name;
    }

    final labels = _queueTabs.keys.map(label).toList();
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
                _tab = _queueTabs.keys.elementAt(labels.indexOf(l));
              }),
            ),
            Expanded(
              child: AsyncBody<Paged<BorrowRequest>>(
                value: value,
                onRefresh: () async => ref.invalidate(staffQueueProvider(query)),
                builder: (page) => page.items.isEmpty
                    ? ListView(
                        children: const [
                          SizedBox(height: 60),
                          EmptyView('Không có đơn mượn', icon: CupertinoIcons.tray),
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
  final waitingTransfer = r.items.any((i) => i.waitingTransfer);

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

  /// The goods were checked: the student is told to come.
  Future<void> labAccept() async {
    if (!await confirmAction(context, 'Đã kiểm tra đủ hàng? Sinh viên sẽ được báo đến nhận.', confirm: 'Chấp nhận')) return;
    if (!context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/borrow-requests/${r.id}/lab-accept');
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
              subtitle: line.waitingTransfer ? 'Đang chờ chuyển từ ${line.sourceRoomCode}' : 'Sẵn sàng giao',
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
                    onPressed: line.waitingTransfer ? null : () => open(IssueReplacementScreen(request: r, line: line)),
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
      FilledButton(
        onPressed: waitingTransfer ? null : labAccept,
        child: Text(waitingTransfer ? 'Đang chờ chuyển giữa các lab' : 'Chấp nhận đơn'),
      ),
    if (r.status == 'Ready')
      FilledButton(onPressed: () => open(HandoverScreen(request: r)), child: const Text('Xác minh và bàn giao')),
    if (r.isActiveLoan) ...[
      FilledButton(onPressed: () => open(ReturnScreen(request: r)), child: const Text('Kiểm tra nhận trả')),
      const SizedBox(height: 10),
      OutlinedButton(onPressed: () => open(ReplaceDamagedScreen(request: r)), child: const Text('Đổi thiết bị hỏng')),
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
    }, success: 'Đã bàn giao đồ cho sinh viên');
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
        FilledButton(onPressed: _saving ? null : _submit, child: const Text('Giao đồ')),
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
            PhotoResultCard(_photo!, onRetake: _takePhoto),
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
  const ReturnScreen({super.key, required this.request});

  final BorrowRequest request;

  @override
  ConsumerState<ReturnScreen> createState() => _ReturnScreenState();
}

class _ReturnScreenState extends ConsumerState<ReturnScreen> {
  HandoverPhoto? _photo;

  /// Condition per per-unit line; '' = not returned now.
  final _conditions = <String, String>{};

  /// Returned quantity per consumable line; absent = not returned now.
  final _quantities = <String, int>{};
  Json? _cabinet;

  /// True once the staff picked [_cabinet] by hand, so a suggestion no longer replaces it.
  bool _cabinetChosen = false;
  List<({Json cabinet, bool holdsNow})> _suggestions = const [];

  /// The returned components [_suggestions] were requested for, sorted and joined.
  String _suggestedFor = '';
  bool _saving = false;

  BorrowRequest get r => widget.request;
  List<BorrowItem> get _lines => r.items.where((i) => i.status == 'Issued').toList();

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

  Future<void> _takePhoto() async {
    final photo = await takeHandoverPhoto(context, ref, requestId: r.id, photoType: 'Return');
    if (photo != null) setState(() => _photo = photo);
  }

  Future<void> _submit() async {
    if (_photo == null) return showMessage(context, 'Chụp ảnh đồ trả trước', error: true);
    final lines = <Json>[];
    for (final item in _lines) {
      if (item.isConsumable) {
        if (_quantities.containsKey(item.id)) {
          lines.add({'borrowItemId': item.id, 'returnedQuantity': _quantities[item.id]});
        }
      } else if ((_conditions[item.id] ?? '').isNotEmpty) {
        lines.add({'borrowItemId': item.id, 'condition': _conditions[item.id]});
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
        'lines': lines,
      });
    }, success: 'Đã ghi nhận trả đồ');
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context);
  }

  Widget _line(BorrowItem item) {
    final details = [
      if (item.itemCode != null) 'Thiết bị ${item.itemCode}',
      if (item.serialNumber != null) 'Serial ${item.serialNumber}',
      if (item.isConsumable) 'Đã giao ${item.quantity} ${item.unit}',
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
          const SectionCaption('Ảnh nhận trả'),
          if (_photo == null)
            _StepRow(CupertinoIcons.camera_fill, AppColors.primary, 'Chụp đồ đã trả', onTap: _takePhoto)
          else
            PhotoResultCard(_photo!, onRetake: _takePhoto),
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
            'Thiết bị hỏng sẽ bị loại bỏ, thiết bị mất được đánh dấu mất. Vật tư không trả được tính là đã dùng hết.',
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

/// Mid-loan swap of a damaged per-unit line: photo the broken unit, then issue a replacement.
class ReplaceDamagedScreen extends ConsumerStatefulWidget {
  const ReplaceDamagedScreen({super.key, required this.request});

  final BorrowRequest request;

  @override
  ConsumerState<ReplaceDamagedScreen> createState() => _ReplaceDamagedScreenState();
}

class _ReplaceDamagedScreenState extends ConsumerState<ReplaceDamagedScreen> {
  BorrowItem? _line;
  HandoverPhoto? _photo;
  bool _saving = false;

  BorrowRequest get r => widget.request;

  Future<void> _takePhoto() async {
    final p = await takeHandoverPhoto(context, ref, requestId: r.id, photoType: 'Return');
    if (p != null) setState(() => _photo = p);
  }

  Future<void> _submit() async {
    if (_line == null || _photo == null) return;
    setState(() => _saving = true);
    try {
      final data = await ref.read(apiProvider).post('/api/borrow-requests/${r.id}/replace-damaged',
          body: {'borrowItemId': _line!.id, 'photoId': _photo!.id}) as Json;
      if (!mounted) return;
      final replacementId = data['replacementBorrowItemId'] as String?;
      final waiting = data['waitingTransfer'] as bool? ?? false;
      if (replacementId == null) {
        showMessage(context, 'Không còn thiết bị thay thế. Sinh viên tiếp tục mà không có linh kiện này.');
      } else if (waiting) {
        showMessage(context, 'Đang chờ chuyển thiết bị thay thế từ ${data['sourceRoomCode']}');
      } else {
        showMessage(context, 'Đã ghi nhận thiết bị hỏng, giờ hãy phát thiết bị thay thế');
      }
      Navigator.pop(context);
    } on ApiException catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final lines = r.items.where((i) => i.status == 'Issued' && !i.isConsumable).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Đổi thiết bị hỏng')),
      bottomNavigationBar: BottomActions([
        FilledButton(
          onPressed: _saving || _line == null || _photo == null ? null : _submit,
          child: const Text('Đánh dấu hỏng và đổi'),
        ),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: [
          const SectionCaption('1 · Thiết bị hỏng'),
          GroupedSection(
            children: lines.isEmpty
                ? [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('Không có thiết bị đang mượn.', style: AppText.subhead()),
                    ),
                  ]
                : [
                    for (final i in lines)
                      GroupedRow(
                        title: i.componentName,
                        subtitle: ['Thiết bị ${i.itemCode}', if (i.serialNumber != null) 'Serial ${i.serialNumber}'].join(' · '),
                        trailing: _line?.id == i.id
                            ? const Icon(CupertinoIcons.checkmark_alt, color: AppColors.primary, size: 22)
                            : null,
                        chevron: false,
                        onTap: () => setState(() => _line = i),
                      ),
                  ],
          ),
          const SectionCaption('2 · Ảnh thiết bị hỏng'),
          if (_photo == null)
            _StepRow(CupertinoIcons.camera_fill, AppColors.primary, 'Chụp ảnh', onTap: _takePhoto)
          else
            PhotoResultCard(_photo!, onRetake: _takePhoto),
          const SectionFooter(
            'Thiết bị hỏng sẽ bị loại bỏ. Món thay thế lấy từ lab nhận đồ, '
            'hoặc chuyển từ lab khác nếu lab nhận đồ không còn.',
          ),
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
            PhotoResultCard(_photo!, onRetake: _takePhoto),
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
                subtitle: _unit?['serialNumber'] == null ? null : 'Serial ${_unit!['serialNumber']}',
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

class TransfersScreen extends ConsumerWidget {
  const TransfersScreen({super.key});

  Future<void> _receive(BuildContext context, WidgetRef ref, Json t) async {
    final cabinet = await pickCabinet(context, t['pickupRoomId'] as String, title: 'Cất vào tủ');
    if (cabinet == null || !context.mounted) return;
    var itemIds = <dynamic>[];
    if (t['trackingType'] != 'CONSUMABLE') {
      final units = await pickUnits(context,
          componentId: t['componentId'] as String,
          componentName: '${t['componentName']} (từ ${t['sourceRoomCode']})',
          roomId: t['sourceRoomId'] as String,
          count: t['quantity'] as int);
      if (units == null || !context.mounted) return;
      itemIds = units.map((u) => u['itemId']).toList();
    }
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/borrow-requests/${t['borrowRequestId']}/receive', body: {
        'borrowItemId': t['borrowItemId'],
        'toCabinetId': cabinet['cabinetId'],
        'itemIds': itemIds,
      });
    }, success: 'Đã nhận hàng chuyển kho');
    if (ok) ref.invalidate(transfersProvider);
  }

  Future<void> _dispatch(BuildContext context, WidgetRef ref, Json t) async {
    final ok = await runAction(context, () async {
      await ref
          .read(apiProvider)
          .post('/api/borrow-requests/${t['borrowRequestId']}/dispatch', body: {'borrowItemId': t['borrowItemId']});
    }, success: 'Đã báo gửi hàng');
    if (ok) ref.invalidate(transfersProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('Chuyển hàng'), actions: const [NotificationBell()]),
      body: AsyncBody<Paged<Json>>(
        value: ref.watch(transfersProvider),
        onRefresh: () async => ref.invalidate(transfersProvider),
        builder: (page) => page.items.isEmpty
            ? ListView(
                children: const [
                  SizedBox(height: 60),
                  EmptyView('Không có hàng chờ chuyển', icon: CupertinoIcons.arrow_2_squarepath),
                ],
              )
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: page.items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (_, i) {
                  final t = page.items[i];
                  final dispatched = parseDate(t['dispatchedAt']);
                  final canReceive = t['canReceive'] != false;
                  final canDispatch = t['canDispatch'] == true && dispatched == null;
                  return GroupedSection(
                    children: [
                      GroupedRow(
                        leading: const SettingsIcon(CupertinoIcons.arrow_right_arrow_left, AppColors.warning),
                        title: '${t['componentName']} ×${t['quantity']} ${t['unit']}',
                        subtitle: '#${t['requestCode']} · ${t['sourceRoomCode']} → ${t['pickupRoomCode']}'
                            '\n${dispatched == null ? 'Lab chuyển chưa gửi hàng' : 'Đang trên đường, gửi lúc ${formatDateTime(dispatched)}'}',
                        trailing: StatusBadge(trackingLabel(t['trackingType'] as String)),
                        onTap: () => context.push('/staff/borrow/${t['borrowRequestId']}'),
                      ),
                      if (canDispatch)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                          child: FilledButton(
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(40)),
                            onPressed: () => _dispatch(context, ref, t),
                            child: const Text('Đã gửi hàng'),
                          ),
                        ),
                      if (canReceive)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                          child: FilledButton(
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(40)),
                            onPressed: () => _receive(context, ref, t),
                            child: const Text('Nhập kho'),
                          ),
                        ),
                      if (!canReceive && !canDispatch)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: Text('Đang chờ lab nhận xác nhận', style: AppText.subhead()),
                        ),
                    ],
                  );
                },
              ),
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
                      placeholder: 'Mã thiết bị hoặc số serial',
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
              const EmptyView('Nhập mã thiết bị hoặc số serial để tra cứu', icon: CupertinoIcons.qrcode_viewfinder),
            ],
          ],
        );
  }
}

final unitProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  return await ref.watch(apiProvider).get('/api/component-items/$id') as Json;
});

class UnitDetailScreen extends ConsumerWidget {
  const UnitDetailScreen({super.key, required this.id});

  final String id;

  Future<void> _move(BuildContext context, WidgetRef ref, Json u, {required bool anyLab}) async {
    final String roomId;
    if (anyLab) {
      final rooms = await ref.read(apiProvider).getList('/api/lab-rooms', (j) => j);
      if (!context.mounted) return;
      final room = await pickOption<Json>(
        context,
        title: 'Chọn lab',
        options: [for (final r in rooms) SheetOption('${r['roomName']} (${r['roomCode']})', r)],
      );
      if (room == null) return;
      roomId = room['roomId'] as String;
    } else {
      // Lab staff only rearrange the lab the unit is already in.
      final current = await ref.read(apiProvider).get('/api/cabinets/${u['cabinetId']}') as Json;
      roomId = current['roomId'] as String;
    }
    if (!context.mounted) return;
    final cabinet = await pickCabinet(context, roomId, title: 'Chuyển đến tủ');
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
    final status = await pickOption<String>(
      context,
      title: 'Ngừng sử dụng thiết bị này',
      options: const [
        SheetOption('Loại bỏ (hỏng / hết hạn dùng)', 'Retired', danger: true),
        SheetOption('Đánh dấu mất', 'Lost', danger: true),
      ],
    );
    if (status == null || !context.mounted) return;
    final reason = await askText(context, title: status == 'Lost' ? 'Đánh dấu mất' : 'Loại bỏ thiết bị', label: 'Lý do');
    if (reason == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/component-items/$id/retire', body: {'status': status, 'reason': reason});
    }, success: 'Đã cập nhật trạng thái thiết bị');
    if (ok) ref.invalidate(unitProvider(id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    return Scaffold(
      appBar: AppBar(title: const Text('Thiết bị')),
      body: AsyncBody<Json>(
        value: ref.watch(unitProvider(id)),
        onRefresh: () async => ref.invalidate(unitProvider(id)),
        builder: (u) {
          final canManage = user.can('COMPONENT_MANAGE');
          final available = u['status'] == 'Available';
          final enabled = canManage && available;
          final canMove = (canManage || user.can('BORROW_ISSUE')) && available;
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
                    onTap: canMove ? () => _move(context, ref, u, anyLab: canManage) : null,
                  ),
                  GroupedRow(
                    leading: SettingsIcon(CupertinoIcons.trash_fill, enabled ? AppColors.danger : _muted),
                    title: 'Loại bỏ / đánh dấu mất',
                    titleColor: enabled ? AppColors.danger : AppColors.textMuted,
                    onTap: enabled ? () => _retire(context, ref) : null,
                  ),
                ],
              ),
              if (!available)
                const SectionFooter('Chỉ chuyển hoặc loại bỏ được thiết bị đang sẵn có.')
              else if (!canManage)
                const SectionFooter('Chuyển được giữa các tủ trong lab này. Việc khác cần quản lý kho.'),
            ],
          );
        },
      ),
    );
  }
}
