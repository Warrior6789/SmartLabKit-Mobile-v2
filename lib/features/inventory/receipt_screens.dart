import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../components/components_screens.dart';
import '../notifications/notifications_screen.dart';
import 'inventory_widgets.dart';
import 'stock_report_screens.dart';

const _statusFilters = {'All': null, 'Completed': 'Completed', 'Cancelled': 'Cancelled'};

/// Same limit as the server (StockReceiptLineRequestValidator.MaxQuantity).
const _maxQuantity = 10000;

typedef ReceiptQuery = ({String? status, String search});

/// Stock receipts, first page; [PagedList] loads the rest on scroll.
final receiptsProvider = FutureProvider.autoDispose.family<Paged<Json>, ReceiptQuery>((ref, q) {
  return _loadReceipts(ref.watch(apiProvider), q, 1);
});

Future<Paged<Json>> _loadReceipts(ApiClient api, ReceiptQuery q, int page) => api.getPaged(
      '/api/stock-receipts',
      (j) => j,
      query: {'status': q.status, 'search': q.search},
      page: page,
      size: kPageSize,
    );

final receiptDetailProvider = FutureProvider.autoDispose.family<Json, String>((ref, id) async {
  return await ref.watch(apiProvider).get('/api/stock-receipts/$id') as Json;
});

/// Receipts tab: stock received, newest first.
class ReceiptsScreen extends ConsumerStatefulWidget {
  const ReceiptsScreen({super.key});

  @override
  ConsumerState<ReceiptsScreen> createState() => _ReceiptsScreenState();
}

class _ReceiptsScreenState extends ConsumerState<ReceiptsScreen> {
  String _filter = 'All';
  String _search = '';
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = (status: _statusFilters[_filter], search: _search);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
              child: Row(children: [
                Expanded(
                  child: CupertinoSearchTextField(
                    controller: _searchController,
                    placeholder: 'Mã, nhà cung cấp hoặc hóa đơn',
                    style: AppText.body(),
                    onSubmitted: (v) => setState(() => _search = v.trim()),
                    onSuffixTap: () {
                      _searchController.clear();
                      setState(() => _search = '');
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'Phiếu nhập mới',
                  onPressed: () async {
                    await context.push('/inventory/receipts/new');
                    ref.invalidate(receiptsProvider);
                  },
                  icon: const Icon(CupertinoIcons.plus),
                ),
                const NotificationBell(),
              ]),
            ),
            FilterBar(
              labels: _statusFilters.keys.toList(),
              selected: _filter,
              onSelected: (f) => setState(() => _filter = f),
            ),
            Expanded(
              child: AsyncBody<Paged<Json>>(
                value: ref.watch(receiptsProvider(q)),
                onRefresh: () async => ref.invalidate(receiptsProvider),
                builder: (page) => page.items.isEmpty
                    ? ListView(children: const [
                        SizedBox(height: 60),
                        EmptyView('Không có phiếu nhập.', icon: CupertinoIcons.tray_arrow_down),
                      ])
                    : PagedList<Json>(
                        firstPage: page,
                        loadPage: (p) => _loadReceipts(ref.read(apiProvider), q, p),
                        build: (items) => [
                          GroupedSection(
                            dividerIndent: 58,
                            children: [
                              for (final r in items)
                                GroupedRow(
                                  leading: SettingsIcon(
                                    CupertinoIcons.tray_arrow_down_fill,
                                    r['status'] == 'Cancelled' ? AppColors.neutral : AppColors.indigo,
                                  ),
                                  title: '${r['receiptCode']}',
                                  // Code and date only; supplier, amount and items are on the detail page.
                                  subtitle: formatDate(parseDate(r['receivedAt'])),
                                  trailing: r['status'] == 'Cancelled' ? const StatusBadge('Cancelled') : null,
                                  onTap: () async {
                                    await context.push('/inventory/receipts/${r['receiptId']}');
                                    ref.invalidate(receiptsProvider);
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

/// One receipt: details, lines with their serial numbers, the invoice file; edit or cancel while it is valid.
class ReceiptDetailScreen extends ConsumerWidget {
  const ReceiptDetailScreen({super.key, required this.id});

  final String id;

  Future<void> _cancel(BuildContext context, WidgetRef ref) async {
    final reason = await askText(context, title: 'Hủy phiếu nhập', label: 'Lý do hủy phiếu?', confirm: 'Hủy phiếu');
    if (reason == null || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).post('/api/stock-receipts/$id/cancel', body: {'reason': reason});
    }, success: 'Đã hủy phiếu nhập kho');
    if (ok) ref.invalidate(receiptDetailProvider(id));
  }

  /// Sends the picked invoice as `file`. Bytes work everywhere; a file path does not exist in the web build.
  Future<void> _send(BuildContext context, WidgetRef ref, Future<MultipartFile> part) async {
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).put('/api/stock-receipts/$id/invoice', body: FormData.fromMap({'file': await part}));
    }, success: 'Đã tải hóa đơn');
    if (ok) ref.invalidate(receiptDetailProvider(id));
  }

  Future<void> _upload(BuildContext context, WidgetRef ref) async {
    final source = await pickOption<String>(context, title: 'Thêm hóa đơn', options: const [
      SheetOption('Chụp ảnh', 'camera'),
      SheetOption('Thư viện ảnh', 'gallery'),
      SheetOption('File PDF', 'pdf'),
    ]);
    if (source == null || !context.mounted) return;
    if (source == 'pdf') {
      final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
      final file = files.isEmpty ? null : files.first;
      if (file == null || !context.mounted) return;
      return _send(context, ref, file.readAsBytes().then((b) => MultipartFile.fromBytes(b, filename: file.name)));
    }
    final photo = await ImagePicker().pickImage(
      source: source == 'camera' ? ImageSource.camera : ImageSource.gallery,
      maxWidth: 2000,
      imageQuality: 85,
    );
    if (photo == null || !context.mounted) return;
    return _send(context, ref, photo.readAsBytes().then((b) => MultipartFile.fromBytes(b, filename: photo.name)));
  }

  Future<void> _removeInvoice(BuildContext context, WidgetRef ref) async {
    if (!await confirmAction(context, 'Xóa file hóa đơn của phiếu này?', confirm: 'Xóa') || !context.mounted) return;
    final ok = await runAction(context, () async {
      await ref.read(apiProvider).delete('/api/stock-receipts/$id/invoice');
    }, success: 'Đã xóa hóa đơn');
    if (ok) ref.invalidate(receiptDetailProvider(id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(receiptDetailProvider(id));
    final r = value.value;
    final active = r?['status'] == 'Completed';
    return Scaffold(
      appBar: AppBar(
        title: Text(r?['receiptCode'] as String? ?? 'Phiếu nhập'),
        actions: [
          if (r != null && active)
            MoreMenu([
              MenuAction('Sửa thông tin', CupertinoIcons.pencil, () async {
                await context.push('/inventory/receipts/$id/edit', extra: r);
                ref.invalidate(receiptDetailProvider(id));
              }),
              MenuAction('Hủy phiếu', CupertinoIcons.xmark_circle, () => _cancel(context, ref), danger: true),
            ]),
          const SizedBox(width: 4),
        ],
      ),
      body: AsyncBody<Json>(
        value: value,
        onRefresh: () async => ref.invalidate(receiptDetailProvider(id)),
        builder: (r) {
          final lines = parseList(r['items'], (j) => j);
          final invoiceUrl = r['invoiceUrl'] as String?;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              Text(formatMoney(r['totalAmount'] as num?), style: AppText.largeTitle()),
              Text(r['totalAmountInWords'] as String, style: AppText.subhead()),
              if (r['status'] == 'Cancelled') ...[
                const SectionCaption('Đã hủy'),
                GroupedSection(children: [
                  ValueRow('Người hủy', r['cancelledByName'] as String? ?? '—'),
                  ValueRow('Ngày hủy', formatDate(parseDate(r['cancelledAt']))),
                  ValueRow('Lý do', r['cancelReason'] as String? ?? '—'),
                ]),
                const SectionFooter('Hàng của phiếu này đã được trừ khỏi kho.'),
              ],
              const SectionCaption('Chi tiết'),
              GroupedSection(children: [
                ValueRow('Nhà cung cấp', r['supplierName'] as String),
                ValueRow('Ngày nhận', formatDate(parseDate(r['receivedAt']))),
                if (r['invoiceNumber'] != null) ValueRow('Số hóa đơn', r['invoiceNumber'] as String),
                if (r['invoiceDate'] != null) ValueRow('Ngày hóa đơn', formatDate(parseDate(r['invoiceDate']))),
                ValueRow('Người tạo', r['createdByName'] as String),
                if (r['note'] != null) ValueRow('Ghi chú', r['note'] as String),
              ]),
              const SectionCaption('File hóa đơn'),
              GroupedSection(dividerIndent: 58, children: [
                if (invoiceUrl != null)
                  GroupedRow(
                    leading: const SettingsIcon(CupertinoIcons.doc_fill, AppColors.primary),
                    title: 'Mở hóa đơn',
                    onTap: () => openUrl(context, invoiceUrl),
                  ),
                if (active)
                  GroupedRow(
                    leading: const SettingsIcon(CupertinoIcons.arrow_up_doc_fill, AppColors.indigo),
                    title: invoiceUrl == null ? 'Thêm hóa đơn' : 'Thay hóa đơn',
                    onTap: () => _upload(context, ref),
                  ),
                if (active && invoiceUrl != null)
                  GroupedRow(
                    leading: const SettingsIcon(CupertinoIcons.trash_fill, AppColors.danger),
                    title: 'Xóa hóa đơn',
                    titleColor: AppColors.danger,
                    onTap: () => _removeInvoice(context, ref),
                  ),
                if (!active && invoiceUrl == null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('Chưa có hóa đơn.', style: AppText.subhead()),
                  ),
              ]),
              SectionCaption('Mặt hàng (${lines.length})'),
              for (final l in lines) ...[
                _LineCard(l),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _LineCard extends StatelessWidget {
  const _LineCard(this.line);

  final Json line;

  @override
  Widget build(BuildContext context) {
    final units = parseList(line['units'], (j) => j);
    final differs = line['documentQuantity'] != line['quantity'];
    return GroupedSection(children: [
      GroupedRow(
        title: line['componentName'] as String,
        subtitle: [
          line['componentCode'] as String,
          'Tủ ${line['cabinetCode']}',
          '${line['quantity']} ${line['unit']} × ${formatMoney(line['unitPrice'] as num?)}',
          if (differs) 'hóa đơn ghi ${line['documentQuantity']}',
        ].join(' · '),
        trailing: Text(formatMoney(line['subTotal'] as num), style: AppText.headline()),
        onTap: () => context.push('/components/${line['componentId']}'),
      ),
      for (final u in units)
        GroupedRow(
          title: u['itemCode'] as String,
          subtitle: [
            if (u['serialNumber'] != null) 'S/N ${u['serialNumber']}',
            if (u['warrantyExpiresAt'] != null) 'bảo hành đến ${formatDate(parseDate(u['warrantyExpiresAt']))}',
          ].join(' · '),
          onTap: () => context.push('/staff/units/${u['itemId']}'),
        ),
    ]);
  }
}

// ───────────────────────────── New / edit receipt ─────────────────────────────

class _Unit {
  String serial = '';
  String hardware = '';
  DateTime? warranty;
}

class _Line {
  _Line({required this.component, required this.cabinet, required this.quantity, this.documentQuantity, required this.price, required this.units});

  final ComponentSummary component;
  final Json cabinet;
  final int quantity;
  final int? documentQuantity;
  final int price;
  final List<_Unit> units;

  Json toJson() => {
        'componentId': component.id,
        'cabinetId': cabinet['cabinetId'],
        'quantity': quantity,
        'documentQuantity': documentQuantity,
        'unitPrice': price,
        'units': [
          for (final u in units)
            {
              'serialNumber': u.serial.trim(),
              if (u.hardware.trim().isNotEmpty) 'hardwareVersion': u.hardware.trim(),
              if (u.warranty != null) 'warrantyExpiresAt': u.warranty!.toUtc().toIso8601String(),
            },
        ],
      };
}

/// New receipt, or its header only when [initial] is set: the server does not allow editing the lines.
class ReceiptFormScreen extends ConsumerStatefulWidget {
  const ReceiptFormScreen({super.key, this.initial});

  final Json? initial;

  @override
  ConsumerState<ReceiptFormScreen> createState() => _ReceiptFormScreenState();
}

class _ReceiptFormScreenState extends ConsumerState<ReceiptFormScreen> {
  late final _supplier = TextEditingController(text: widget.initial?['supplierName'] as String?);
  late final _invoiceNo = TextEditingController(text: widget.initial?['invoiceNumber'] as String?);
  late final _note = TextEditingController(text: widget.initial?['note'] as String?);
  late DateTime _received = parseDate(widget.initial?['receivedAt']) ?? DateTime.now();
  late DateTime? _invoiceDate = parseDate(widget.initial?['invoiceDate']);
  final _lines = <_Line>[];
  bool _saving = false;
  ApiException? _error;

  bool get _editing => widget.initial != null;

  @override
  void dispose() {
    _supplier.dispose();
    _invoiceNo.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Null when left empty, so optional fields are really absent.
  String? _text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  Future<DateTime?> _date(String title, DateTime initial) {
    final now = DateTime.now();
    return pickDate(context, title: title, initial: initial, minimum: DateTime(now.year - 5), maximum: now);
  }

  Future<void> _editLine([int? index]) async {
    final line = await Navigator.of(context).push<_Line>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _LineFormScreen(initial: index == null ? null : _lines[index]),
    ));
    if (line == null || !mounted) return;
    setState(() => index == null ? _lines.add(line) : _lines[index] = line);
  }

  String? _problem() {
    if (_supplier.text.trim().isEmpty) return 'Nhập nhà cung cấp';
    if (_editing) return null;
    if (_lines.isEmpty) return 'Thêm ít nhất 1 linh kiện';
    final seen = <String>{};
    for (final l in _lines) {
      if (!seen.add('${l.component.id}/${l.cabinet['cabinetId']}')) {
        return '${l.component.name} bị lặp trong cùng một tủ';
      }
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) return setState(() => _error = ApiException(problem));
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = {
      'supplierName': _supplier.text.trim(),
      'invoiceNumber': _text(_invoiceNo),
      'invoiceDate': _invoiceDate?.toUtc().toIso8601String(),
      'note': _text(_note),
      'receivedAt': _received.toUtc().toIso8601String(),
    };
    try {
      final api = ref.read(apiProvider);
      if (_editing) {
        await api.put('/api/stock-receipts/${widget.initial!['receiptId']}', body: body);
        if (!mounted) return;
        showMessage(context, 'Đã lưu phiếu nhập');
        closePage(context);
      } else {
        final created = await api.post('/api/stock-receipts', body: {
          ...body,
          'items': [for (final l in _lines) l.toJson()],
        }) as Json;
        if (!mounted) return;
        showMessage(context, 'Đã nhập kho ${created['receiptCode']}');
        ref.invalidate(receiptsProvider);
        // Straight to the receipt, where the invoice file can be attached.
        context.pushReplacement('/inventory/receipts/${created['receiptId']}');
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _lines.fold<int>(0, (sum, l) => sum + l.quantity * l.price);
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Sửa phiếu nhập' : 'Phiếu nhập mới'),
        actions: saveAction(saving: _saving, onPressed: _save, label: _editing ? 'Lưu' : 'Nhập kho'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          LabeledField('Nhà cung cấp', _supplier),
          LabeledField('Số hóa đơn', _invoiceNo, hint: 'Không bắt buộc'),
          const SectionCaption('Ngày tháng'),
          GroupedSection(children: [
            GroupedRow(
              title: 'Ngày nhận',
              trailing: Text(formatDate(_received), style: AppText.body(color: AppColors.textMuted)),
              onTap: () async {
                final d = await _date('Ngày nhận', _received);
                if (d != null) setState(() => _received = d);
              },
            ),
            GroupedRow(
              title: 'Ngày hóa đơn',
              trailing: Text(formatDate(_invoiceDate), style: AppText.body(color: AppColors.textMuted)),
              onTap: () async {
                final d = await _date('Ngày hóa đơn', _invoiceDate ?? _received);
                if (d != null) setState(() => _invoiceDate = d);
              },
            ),
          ]),
          LabeledField('Ghi chú', _note, hint: 'Không bắt buộc', maxLines: 2),
          if (_editing)
            const SectionFooter('Không sửa được mặt hàng. Hãy hủy phiếu và tạo phiếu mới.')
          else ...[
            SectionCaption(_lines.isEmpty ? 'Danh sách linh kiện' : 'Mặt hàng · ${formatMoney(total)}'),
            GroupedSection(
              dividerIndent: 16,
              children: [
                for (var i = 0; i < _lines.length; i++)
                  GroupedRow(
                    title: _lines[i].component.name,
                    subtitle: 'Tủ ${_lines[i].cabinet['cabinetCode']} · '
                        '${_lines[i].quantity} ${_lines[i].component.unit} × ${formatMoney(_lines[i].price)}',
                    trailing: IconButton(
                      tooltip: 'Xóa',
                      icon: const Icon(CupertinoIcons.minus_circle_fill, color: AppColors.danger),
                      onPressed: () => setState(() => _lines.removeAt(i)),
                    ),
                    chevron: false,
                    onTap: () => _editLine(i),
                  ),
                GroupedRow(
                  title: 'Thêm linh kiện',
                  titleColor: AppColors.primary,
                  onTap: () => _editLine(),
                ),
              ],
            ),
          ],
          ErrorBanner(_error),
        ],
      ),
    );
  }
}

/// One line of a new receipt: what, where, how many, how much; a serial per unit for high-value components.
class _LineFormScreen extends ConsumerStatefulWidget {
  const _LineFormScreen({this.initial});

  final _Line? initial;

  @override
  ConsumerState<_LineFormScreen> createState() => _LineFormScreenState();
}

class _LineFormScreenState extends ConsumerState<_LineFormScreen> {
  late ComponentSummary? _component = widget.initial?.component;
  late Json? _cabinet = widget.initial?.cabinet;
  late final _quantity = TextEditingController(text: widget.initial?.quantity.toString());
  late final _document = TextEditingController(text: widget.initial?.documentQuantity?.toString());
  late final _price = TextEditingController(text: widget.initial?.price.toString());
  late final List<_Unit> _units = [...?widget.initial?.units];
  String? _error;

  bool get _highValue => _component?.trackingType == 'HIGH_VALUE';

  @override
  void dispose() {
    _quantity.dispose();
    _document.dispose();
    _price.dispose();
    super.dispose();
  }

  /// One block of serial fields per unit, following the quantity.
  void _syncUnits() {
    final wanted = _highValue ? (int.tryParse(_quantity.text) ?? 0).clamp(0, 50) : 0;
    setState(() {
      while (_units.length < wanted) {
        _units.add(_Unit());
      }
      if (_units.length > wanted) _units.removeRange(wanted, _units.length);
    });
  }

  Future<void> _pickComponent() async {
    final picked = await Navigator.of(context).push<ComponentSummary>(
      MaterialPageRoute(builder: (_) => _ComponentPickerScreen(roomId: _cabinet?['roomId'] as String?)),
    );
    if (picked == null) return;
    _component = picked;
    _error = _labProblem(picked, _cabinet);
    _syncUnits();
  }

  Future<void> _pickCabinet() async {
    final cabinet = await pickRoomCabinet(context, ref, title: 'Cất vào tủ');
    if (cabinet != null) {
      setState(() {
        _cabinet = cabinet;
        _error = _component == null ? null : _labProblem(_component!, cabinet);
      });
    }
  }

  /// A lab only takes in the components on its list (web: Phòng lab → Linh kiện).
  String? _labProblem(ComponentSummary component, Json? cabinet) {
    final roomCode = cabinet?['roomCode'] as String?;
    if (roomCode == null || component.roomCodes.contains(roomCode)) return null;
    return '$roomCode không nhận ${component.name}. Chọn tủ của lab khác hoặc nhờ quản lý kho thêm vào danh sách lab';
  }

  Future<void> _pickWarranty(_Unit unit) async {
    final now = DateTime.now();
    final d = await pickDate(
      context,
      title: 'Bảo hành đến',
      initial: unit.warranty ?? DateTime(now.year + 1, now.month, now.day),
      minimum: DateTime(now.year - 1),
      maximum: DateTime(now.year + 20),
    );
    if (d != null) setState(() => unit.warranty = d);
  }

  void _done() {
    final quantity = int.tryParse(_quantity.text);
    final price = int.tryParse(_price.text);
    final labProblem = _component == null ? null : _labProblem(_component!, _cabinet);
    if (labProblem != null) return setState(() => _error = labProblem);
    final problem = _component == null
        ? 'Chọn linh kiện'
        : _cabinet == null
            ? 'Chọn tủ cất hàng'
            : quantity == null || quantity < 1 || quantity > _maxQuantity
                ? 'Số lượng phải từ 1 đến $_maxQuantity'
                : price == null
                    ? 'Nhập đơn giá'
                    : _highValue && quantity > 50
                        ? 'Thiết bị đắt tiền nhập tối đa 50 máy mỗi dòng trên mobile'
                        : _highValue && _units.any((u) => u.serial.trim().isEmpty)
                            ? 'Nhập serial cho đủ $quantity máy'
                            : null;
    if (problem != null) return setState(() => _error = problem);
    Navigator.of(context).pop(_Line(
      component: _component!,
      cabinet: _cabinet!,
      quantity: quantity!,
      documentQuantity: int.tryParse(_document.text),
      price: price!,
      units: _units,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cabinet = _cabinet;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mặt hàng'),
        actions: saveAction(saving: false, onPressed: _done, label: 'Xong'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          const SectionCaption('Linh kiện'),
          GroupedSection(children: [
            GroupedRow(
              title: _component?.name ?? 'Chọn linh kiện',
              titleColor: _component == null ? AppColors.primary : null,
              subtitle: _component == null ? null : '${_component!.code} · ${trackingLabel(_component!.trackingType)}',
              onTap: _pickComponent,
            ),
          ]),
          const SectionCaption('Nơi cất'),
          GroupedSection(children: [
            GroupedRow(
              title: cabinet == null ? 'Chọn tủ' : '${cabinet['cabinetCode']} – ${cabinet['cabinetName']}',
              titleColor: cabinet == null ? AppColors.primary : null,
              onTap: _pickCabinet,
            ),
          ]),
          LabeledField('Số lượng thực nhận', _quantity, digitsOnly: true, onChanged: (_) => _syncUnits()),
          LabeledField('Số lượng trên hóa đơn', _document, digitsOnly: true, hint: 'Để trống nếu bằng số thực nhận'),
          LabeledField('Đơn giá (đồng)', _price, digitsOnly: true),
          if (_units.isNotEmpty) const SectionFooter('Thiết bị giá trị cao: nhập thông tin từng máy.'),
          for (var i = 0; i < _units.length; i++) ...[
            SectionCaption('Máy ${i + 1}'),
            _UnitFields(
              key: ObjectKey(_units[i]),
              unit: _units[i],
              onPickWarranty: () => _pickWarranty(_units[i]),
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: AppText.subhead(color: AppColors.danger)),
            ),
        ],
      ),
    );
  }
}

class _UnitFields extends StatelessWidget {
  const _UnitFields({super.key, required this.unit, required this.onPickWarranty});

  final _Unit unit;
  final VoidCallback onPickWarranty;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          initialValue: unit.serial,
          style: AppText.body(),
          decoration: const InputDecoration(hintText: 'Số serial'),
          onChanged: (v) => unit.serial = v,
        ),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: unit.hardware,
          style: AppText.body(),
          decoration: const InputDecoration(hintText: 'Phiên bản phần cứng (không bắt buộc)'),
          onChanged: (v) => unit.hardware = v,
        ),
        const SizedBox(height: 8),
        GroupedSection(children: [
          GroupedRow(
            title: 'Bảo hành đến',
            trailing: Text(formatDate(unit.warranty), style: AppText.body(color: AppColors.textMuted)),
            onTap: onPickWarranty,
          ),
        ]),
      ],
    );
  }
}

/// Search the catalog and return the chosen component.
class _ComponentPickerScreen extends ConsumerStatefulWidget {
  const _ComponentPickerScreen({this.roomId});

  /// Lab of the chosen cabinet: only the components it takes in.
  final String? roomId;

  @override
  ConsumerState<_ComponentPickerScreen> createState() => _ComponentPickerScreenState();
}

class _ComponentPickerScreenState extends ConsumerState<_ComponentPickerScreen> {
  Timer? _debounce;
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _query = value.trim());
    });
  }

  Future<Paged<ComponentSummary>> _load(int page) => ref
      .read(apiProvider)
      .getPaged('/api/components', ComponentSummary.new,
          query: {'search': _query, 'roomId': widget.roomId}, page: page, size: kPageSize);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Chọn linh kiện')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: CupertinoSearchTextField(
              autofocus: true,
              placeholder: 'Tìm theo tên hoặc mã',
              style: AppText.body(),
              onChanged: _onChanged,
            ),
          ),
          Expanded(
            child: FutureBuilder<Paged<ComponentSummary>>(
              key: ValueKey(_query),
              future: _load(1),
              builder: (context, snapshot) {
                if (snapshot.hasError) return ErrorView(snapshot.error!, onRetry: () async => setState(() {}));
                final first = snapshot.data;
                if (first == null) return const Center(child: CupertinoActivityIndicator());
                if (first.items.isEmpty) {
                  return const EmptyView('Không tìm thấy linh kiện.', icon: CupertinoIcons.cube_box);
                }
                return PagedList<ComponentSummary>(
                  firstPage: first,
                  loadPage: _load,
                  build: (items) => [
                    GroupedSection(children: [
                      for (final c in items)
                        GroupedRow(
                          title: c.name,
                          subtitle: '${c.code} · ${trackingLabel(c.trackingType)}',
                          onTap: () => Navigator.of(context).pop(c),
                        ),
                    ]),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
