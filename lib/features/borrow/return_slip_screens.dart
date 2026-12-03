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
import '../staff/staff_screens.dart';
import 'borrow_screens.dart';

/// One component on a return slip.
class ReturnSlipItem {
  ReturnSlipItem(this.json);

  final Json json;

  String get borrowItemId => json['borrowItemId'] as String;
  String get componentName => json['componentName'] as String;
  String get unit => json['unit'] as String;
  String? get itemCode => json['itemCode'] as String?;
  String? get serialNumber => json['serialNumber'] as String?;
  int get borrowedQuantity => json['borrowedQuantity'] as int;
  int get quantity => json['quantity'] as int;
  String get lineStatus => json['lineStatus'] as String;
  int? get returnedQuantity => json['returnedQuantity'] as int?;
  bool get isConsumable => json['trackingType'] == 'CONSUMABLE';

  String get subtitle => isConsumable
      ? '$quantity/$borrowedQuantity $unit'
      : [itemCode, serialNumber].whereType<String>().join(' · ');
}

/// A return slip: the student asks, the lab approves and picks the day, the goods are received against it.
class ReturnSlip {
  ReturnSlip(this.json);

  final Json json;

  String get id => json['returnSlipId'] as String;
  String get code => json['slipCode'] as String;
  String get status => json['status'] as String;
  DateTime? get appointment => parseDate(json['appointmentDate']);
  DateTime? get dueDate => parseDate(json['dueDate']);
  String get requestId => json['borrowRequestId'] as String;
  String get requestCode => json['requestCode'] as String;
  String get requesterId => json['requesterId'] as String;
  String get requesterName => json['requesterName'] as String;
  String? get studentCode => json['studentCode'] as String?;
  String? get projectTitle => json['projectTitle'] as String?;
  String get labLabel => '${json['roomCode']} · ${json['roomName']}';
  int get itemCount => json['itemCount'] as int? ?? 0;
  String? get note => json['note'] as String?;
  String? get createdBy => json['createdBy'] as String?;
  String? get reviewComment => json['reviewComment'] as String?;
  DateTime? get receivedAt => parseDate(json['receivedAt']);
  bool get canCancel => json['canCancel'] as bool? ?? false;
  bool get isOpen => status == 'Pending' || status == 'Approved';
  List<ReturnSlipItem> get items => parseList(json['items'], ReturnSlipItem.new);
}

final returnSlipProvider = FutureProvider.autoDispose.family<ReturnSlip, String>((ref, id) async {
  return ReturnSlip(await ref.watch(apiProvider).get('/api/return-slips/$id') as Json);
});

/// Slips of the staff's labs that still need work: waiting for approval or for the goods.
final labReturnSlipsProvider = FutureProvider.autoDispose<List<ReturnSlip>>((ref) async {
  final api = ref.watch(apiProvider);
  final all = <ReturnSlip>[];
  for (final status in const ['Pending', 'Approved']) {
    for (var page = 1;; page++) {
      final p = await api.getPaged('/api/return-slips', ReturnSlip.new, query: {'status': status}, page: page, size: 100);
      all.addAll(p.items);
      if (p.items.isEmpty || all.where((s) => s.status == status).length >= p.totalCount) break;
    }
  }
  return all;
});

/// Days from today to [day]; negative once it has passed.
int daysUntil(DateTime day) {
  final now = DateTime.now();
  return DateTime(day.year, day.month, day.day).difference(DateTime(now.year, now.month, now.day)).inDays;
}

String _shortDate(DateTime d) => formatDate(d).substring(0, 5);

String _longDate(DateTime d) => '${d.weekday == 7 ? 'Chủ nhật' : 'Thứ ${d.weekday + 1}'}, ${formatDate(d)}';

/// Short text and color of a slip, also used beside the components of a borrow request.
({String text, Color color}) slipStatusText(String status, DateTime? appointment) => switch (status) {
  'Pending' => (text: 'Chờ lab duyệt', color: AppColors.warning),
  'Approved' when daysUntil(appointment!) < 0 => (text: 'Trễ hẹn ${_shortDate(appointment)}', color: AppColors.danger),
  'Approved' => (text: 'Hẹn ${_shortDate(appointment!)}', color: AppColors.primary),
  'Rejected' => (text: 'Bị từ chối', color: AppColors.danger),
  'Completed' => (text: 'Lab đã nhận', color: AppColors.success),
  _ => (text: 'Đã hủy', color: AppColors.textMuted),
};

Widget statusText(({String text, Color color}) s) =>
    Text(s.text, style: AppText.subhead(color: s.color).copyWith(fontWeight: FontWeight.w600));

void _refresh(WidgetRef ref, String slipId, String requestId) {
  ref.invalidate(returnSlipProvider(slipId));
  ref.invalidate(labReturnSlipsProvider);
  ref.invalidate(borrowDetailProvider(requestId));
}

/// The student picks what to bring back. [preselected] comes from a rejected slip being sent again.
class CreateReturnSlipScreen extends ConsumerStatefulWidget {
  const CreateReturnSlipScreen({super.key, required this.request, this.preselected = const {}});

  final BorrowRequest request;
  final Set<String> preselected;

  @override
  ConsumerState<CreateReturnSlipScreen> createState() => _CreateReturnSlipScreenState();
}

class _CreateReturnSlipScreenState extends ConsumerState<CreateReturnSlipScreen> {
  late final List<BorrowItem> _items = widget.request.returnableItems;
  late final Set<String> _selected = {
    for (final i in _items)
      if (widget.preselected.contains(i.id)) i.id,
  };
  final _quantities = <String, TextEditingController>{};
  bool _saving = false;

  TextEditingController _quantity(String id) => _quantities.putIfAbsent(id, TextEditingController.new);

  @override
  void dispose() {
    for (final c in _quantities.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_selected.isEmpty) return showMessage(context, 'Chọn ít nhất 1 linh kiện', error: true);
    final lines = <Json>[];
    for (final item in _items.where((i) => _selected.contains(i.id))) {
      final quantity = item.isConsumable ? int.tryParse(_quantity(item.id).text.trim()) : null;
      if (item.isConsumable && (quantity == null || quantity < 0 || quantity > item.quantity)) {
        return showMessage(context, '${item.componentName}: nhập số còn lại từ 0 đến ${item.quantity}', error: true);
      }
      lines.add({'borrowItemId': item.id, 'quantity': quantity});
    }
    setState(() => _saving = true);
    String? slipId;
    final ok = await runAction(context, () async {
      final slip = await ref.read(apiProvider).post(
        '/api/borrow-requests/${widget.request.id}/return-slips',
        body: {'note': null, 'lines': lines},
      ) as Json;
      slipId = slip['returnSlipId'] as String;
    }, success: 'Đã gửi phiếu trả');
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.pop(context, slipId);
  }

  Widget _check(bool on) => Icon(
    on ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
    color: on ? AppColors.primary : AppColors.neutral,
  );

  @override
  Widget build(BuildContext context) {
    final all = _selected.length == _items.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Trả linh kiện')),
      bottomNavigationBar: BottomActions([
        FilledButton(onPressed: _saving ? null : _submit, child: const Text('Gửi')),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          GroupedSection(
            children: [
              GroupedRow(
                leading: _check(all),
                title: 'Trả hết',
                chevron: false,
                onTap: () => setState(() {
                  final ids = {for (final i in _items) i.id};
                  _selected.clear();
                  if (!all) _selected.addAll(ids);
                }),
              ),
              for (final item in _items)
                GroupedRow(
                  leading: _check(_selected.contains(item.id)),
                  title: item.componentName,
                  subtitle: item.isConsumable
                      ? (_selected.contains(item.id) ? 'Còn lại bao nhiêu? Hết thì nhập 0' : '${item.quantity} ${item.unit}')
                      : [item.itemCode, item.serialNumber].whereType<String>().join(' · '),
                  chevron: false,
                  onTap: () => setState(() => _selected.remove(item.id) ? null : _selected.add(item.id)),
                  trailing: item.isConsumable && _selected.contains(item.id)
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 64,
                              child: CupertinoTextField(
                                controller: _quantity(item.id),
                                keyboardType: TextInputType.number,
                                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                textAlign: TextAlign.center,
                                placeholder: '0',
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text('/ ${item.quantity}', style: AppText.subhead()),
                          ],
                        )
                      : null,
                ),
            ],
          ),
          const SectionFooter('Lab sẽ báo ngày mang lên.'),
        ],
      ),
    );
  }
}

/// One return slip: the student follows it, Lab Staff approve it, pick the day and receive the goods.
class ReturnSlipScreen extends ConsumerWidget {
  const ReturnSlipScreen({super.key, required this.id});

  final String id;

  Future<DateTime?> _pickDay(BuildContext context, ReturnSlip slip) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = slip.dueDate;
    final overdue = due == null || daysUntil(due) < 0;
    final last = overdue ? DateTime(today.year + 1, today.month, today.day) : DateTime(due.year, due.month, due.day);
    final current = slip.appointment;
    final initial = current != null && !current.isBefore(today) && !current.isAfter(last) ? current : today;
    return pickDate(context, title: 'Ngày mang lên', initial: initial, minimum: today, maximum: last);
  }

  /// Approves, or moves the day of an approved slip.
  Future<void> _setDay(BuildContext context, WidgetRef ref, ReturnSlip slip, {required bool approve}) async {
    final day = await _pickDay(context, slip);
    if (day == null || !context.mounted) return;
    final comment = await askText(
      context,
      title: approve ? 'Duyệt, hẹn ${formatDate(day)}' : 'Đổi sang ${formatDate(day)}',
      label: 'Nhắn sinh viên (không bắt buộc)',
      required: false,
      confirm: approve ? 'Duyệt' : 'Đổi ngày',
    );
    if (comment == null || !context.mounted) return;
    String two(int n) => n.toString().padLeft(2, '0');
    await runAction(context, () async {
      await ref.read(apiProvider).post('/api/return-slips/$id/${approve ? 'approve' : 'reschedule'}', body: {
        'appointmentDate': '${day.year}-${two(day.month)}-${two(day.day)}',
        'comment': comment.isEmpty ? null : comment,
      });
    }, success: approve ? 'Đã duyệt phiếu trả' : 'Đã đổi ngày hẹn');
    _refresh(ref, id, slip.requestId);
  }

  Future<void> _reject(BuildContext context, WidgetRef ref, ReturnSlip slip) async {
    final reason = await askText(context, title: 'Từ chối phiếu trả?', label: 'Lý do gửi cho sinh viên', confirm: 'Từ chối');
    if (reason == null || !context.mounted) return;
    await runAction(context, () async {
      await ref.read(apiProvider).post('/api/return-slips/$id/reject', body: {'reason': reason});
    }, success: 'Đã từ chối');
    _refresh(ref, id, slip.requestId);
  }

  Future<void> _cancel(BuildContext context, WidgetRef ref, ReturnSlip slip) async {
    if (!await confirmAction(context, 'Hủy phiếu trả? Các món vẫn đang mượn.', confirm: 'Hủy phiếu', cancel: 'Quay lại')) return;
    if (!context.mounted) return;
    await runAction(context, () async {
      await ref.read(apiProvider).post('/api/return-slips/$id/cancel');
    }, success: 'Đã hủy phiếu');
    _refresh(ref, id, slip.requestId);
  }

  /// Opens the usual return check with only the components of this slip, already marked.
  Future<void> _receive(BuildContext context, WidgetRef ref, ReturnSlip slip) async {
    BorrowRequest? request;
    final ok = await runAction(context, () async {
      request = BorrowRequest(await ref.read(apiProvider).get('/api/borrow-requests/${slip.requestId}') as Json);
    });
    if (!ok || !context.mounted) return;
    await Navigator.of(context).push<void>(CupertinoPageRoute(
      builder: (_) => ReturnScreen(
        request: request!,
        slipId: slip.id,
        planned: {for (final i in slip.items) i.borrowItemId: i.quantity},
      ),
    ));
    _refresh(ref, id, slip.requestId);
    ref.invalidate(staffQueueProvider);
  }

  /// Sends a rejected slip again with the same components marked.
  Future<void> _resend(BuildContext context, WidgetRef ref, ReturnSlip slip) async {
    BorrowRequest? request;
    final ok = await runAction(context, () async {
      request = BorrowRequest(await ref.read(apiProvider).get('/api/borrow-requests/${slip.requestId}') as Json);
    });
    if (!ok || !context.mounted) return;
    if (!request!.canCreateReturnSlip || request!.returnableItems.isEmpty) {
      return showMessage(context, 'Đơn không còn món nào cần phiếu trả', error: true);
    }
    final created = await Navigator.of(context).push<String>(CupertinoPageRoute(
      builder: (_) => CreateReturnSlipScreen(
        request: request!,
        preselected: {for (final i in slip.items) i.borrowItemId},
      ),
    ));
    if (created == null || !context.mounted) return;
    _refresh(ref, id, slip.requestId);
    context.pushReplacement('/return-slips/$created');
  }

  ({String text, Color color})? _result(ReturnSlip slip, ReturnSlipItem item) => switch (item.lineStatus) {
    'Damaged' => (text: 'Hỏng', color: AppColors.danger),
    'Lost' => (text: 'Mất', color: AppColors.danger),
    'Returned' => (
        text: item.isConsumable ? 'Đã trả ${item.returnedQuantity}/${item.borrowedQuantity}' : 'Đã trả',
        color: AppColors.success,
      ),
    _ when slip.status == 'Completed' => (text: 'Chưa mang', color: AppColors.warning),
    _ => null,
  };

  List<Widget> _headline(ReturnSlip slip) {
    if (slip.status == 'Approved') {
      final late = daysUntil(slip.appointment!) < 0;
      return [
        Text('Mang lên ngày', style: AppText.subhead()),
        Text(_longDate(slip.appointment!), style: AppText.largeTitle(color: late ? AppColors.danger : AppColors.primary)),
        if (late) Text('Đã qua ngày hẹn.', style: AppText.subhead(color: AppColors.danger)),
      ];
    }
    final text = switch (slip.status) {
      'Pending' => 'Chờ lab duyệt',
      'Rejected' => 'Lab từ chối',
      'Completed' => 'Lab đã nhận ${formatDate(slip.receivedAt)}',
      _ => 'Đã hủy',
    };
    return [Text(text, style: AppText.largeTitle(color: slipStatusText(slip.status, slip.appointment).color))];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(returnSlipProvider(id));
    final user = ref.watch(sessionProvider).user!;
    final isStaff = user.area == AppArea.labStaff;
    final slip = value.value;
    final mine = slip != null && (slip.requesterId == user.userId || slip.createdBy == user.userId);

    final actions = <Widget>[
      if (slip != null && isStaff && slip.status == 'Pending')
        FilledButton(onPressed: () => _setDay(context, ref, slip, approve: true), child: const Text('Duyệt và chọn ngày')),
      if (slip != null && isStaff && slip.status == 'Approved')
        FilledButton(onPressed: () => _receive(context, ref, slip), child: const Text('Nhận trả')),
      if (slip != null && mine && slip.status == 'Rejected')
        FilledButton(onPressed: () => _resend(context, ref, slip), child: const Text('Tạo lại')),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(slip?.code ?? 'Phiếu trả')),
      bottomNavigationBar: BottomActions(actions),
      body: AsyncBody<ReturnSlip>(
        value: value,
        onRefresh: () async => ref.invalidate(returnSlipProvider(id)),
        builder: (slip) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            ..._headline(slip),
            const SizedBox(height: 4),
            Text(slip.labLabel, style: AppText.body()),
            if (isStaff)
              Text(
                [slip.requesterName, slip.studentCode, 'hạn trả ${formatDate(slip.dueDate)}'].whereType<String>().join(' · '),
                style: AppText.subhead(),
              ),
            if (slip.reviewComment != null)
              Text(
                '${switch (slip.status) { 'Rejected' => 'Lý do: ', 'Cancelled' => '', _ => 'Lab nhắn: ' }}${slip.reviewComment}',
                style: AppText.subhead(color: slip.status == 'Rejected' ? AppColors.danger : AppColors.textMuted),
              ),
            if (slip.note != null) Text('Ghi chú: ${slip.note}', style: AppText.subhead()),
            SectionCaption(slip.status == 'Completed' ? 'Các món' : 'Món cần mang'),
            GroupedSection(
              children: [
                for (final item in slip.items)
                  GroupedRow(
                    title: item.componentName,
                    subtitle: item.subtitle,
                    trailing: switch (_result(slip, item)) { null => null, final r => statusText(r) },
                  ),
              ],
            ),
            if (isStaff && slip.status == 'Pending')
              CupertinoButton(
                onPressed: () => _reject(context, ref, slip),
                child: Text('Từ chối', style: AppText.body(color: AppColors.danger)),
              ),
            if (isStaff && slip.status == 'Approved')
              CupertinoButton(
                onPressed: () => _setDay(context, ref, slip, approve: false),
                child: Text('Đổi ngày hẹn', style: AppText.body(color: AppColors.primary)),
              ),
            if (slip.canCancel)
              CupertinoButton(
                onPressed: () => _cancel(context, ref, slip),
                child: Text('Hủy phiếu', style: AppText.body(color: AppColors.danger)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Slips that need the lab now: waiting for approval, due today or late. Shown as the count on the queue filter.
int slipsNeedingLab(List<ReturnSlip> all) => all
    .where((s) => s.status == 'Pending' || (s.status == 'Approved' && daysUntil(s.appointment!) <= 0))
    .length;

/// Lab Staff: return slips waiting for approval, due today, late and coming.
class LabReturnSlipsScreen extends StatelessWidget {
  const LabReturnSlipsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Phiếu trả')), body: const LabReturnSlipsList());
  }
}

/// The slip sections, also shown inside the staff queue under the "Phiếu trả" filter.
class LabReturnSlipsList extends ConsumerWidget {
  const LabReturnSlipsList({super.key, this.search = ''});

  /// Keyword from the queue's search box: slip code, request code, student name or code, project title.
  final String search;

  bool _matches(ReturnSlip s) {
    final keyword = search.trim().toLowerCase();
    if (keyword.isEmpty) return true;
    final fields = [s.code, s.requestCode, s.requesterName, s.studentCode, s.projectTitle];
    return fields.any((f) => f != null && f.toLowerCase().contains(keyword));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AsyncBody<List<ReturnSlip>>(
        value: ref.watch(labReturnSlipsProvider),
        onRefresh: () async => ref.invalidate(labReturnSlipsProvider),
        builder: (loaded) {
          final all = loaded.where(_matches).toList();
          final approved = all.where((s) => s.status == 'Approved').toList()
            ..sort((a, b) => a.appointment!.compareTo(b.appointment!));
          final sections = <String, List<ReturnSlip>>{
            'Chờ duyệt': all.where((s) => s.status == 'Pending').toList().reversed.toList(),
            'Hôm nay': approved.where((s) => daysUntil(s.appointment!) == 0).toList(),
            'Trễ hẹn': approved.where((s) => daysUntil(s.appointment!) < 0).toList(),
            'Sắp tới': approved.where((s) => daysUntil(s.appointment!) > 0).toList(),
          }..removeWhere((_, slips) => slips.isEmpty);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              if (sections.isEmpty) ...[
                const SizedBox(height: 60),
                EmptyView(
                  search.trim().isEmpty ? 'Không có phiếu trả nào cần xử lý' : 'Không có phiếu trả khớp "${search.trim()}"',
                  icon: CupertinoIcons.tray,
                ),
              ],
              for (final MapEntry(:key, :value) in sections.entries) ...[
                SectionCaption(key),
                GroupedSection(
                  children: [
                    for (final s in value)
                      GroupedRow(
                        title: s.requesterName,
                        subtitle: '${s.code} · ${s.itemCount} linh kiện',
                        trailing: statusText(slipStatusText(s.status, s.appointment)),
                        onTap: () async {
                          await context.push('/return-slips/${s.id}');
                          ref.invalidate(labReturnSlipsProvider);
                        },
                      ),
                  ],
                ),
              ],
            ],
          );
        },
    );
  }
}
