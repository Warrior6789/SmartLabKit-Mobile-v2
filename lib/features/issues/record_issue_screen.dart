import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../staff/staff_pickers.dart';
import '../staff/staff_screens.dart';
import 'issue_screens.dart';

/// Lab staff record a unit as broken, burnt or lost: find the loan (student card, student code, request code or unit
/// code), pick the broken item of that loan, then its photo and state. Units in a cabinet have no loan: their code is
/// entered directly. After saving, the loan is shown again for the next broken item.
class NewIssueReportScreen extends ConsumerStatefulWidget {
  const NewIssueReportScreen({super.key, this.code});

  /// Unit code already known (opened from a loan or a unit page): goes straight to its form and closes after saving.
  final String? code;

  @override
  ConsumerState<NewIssueReportScreen> createState() => _NewIssueReportScreenState();
}

class _NewIssueReportScreenState extends ConsumerState<NewIssueReportScreen> {
  late final _code = TextEditingController(text: widget.code);
  final _description = TextEditingController();

  /// Searching loans, or a unit in its cabinet.
  bool _fromLoan = true;

  /// Loans to choose from when the search finds several.
  List<BorrowRequest> _orders = const [];
  BorrowRequest? _order;

  /// The unit being recorded (`GET /api/issue-reports/lookup`).
  Json? _unit;
  String _type = 'Damaged';
  XFile? _photo;
  Uint8List? _photoBytes;
  bool _replace = false;
  bool _loading = false;
  bool _saving = false;
  ApiException? _error;

  /// A newer search or an edited code makes the running one obsolete.
  int _task = 0;

  Json? get _borrow => _unit?['borrowContext'] as Json?;
  int get _freeUnits => _unit?['freeReplacementUnits'] as int? ?? 0;
  bool get _final => _unit?['confirmsImmediately'] == true;
  bool get _lost => _type == 'Lost';
  bool get _canReplace => _borrow != null && !_lost;
  bool get _wantsReplacement => _canReplace && _replace && _freeUnits > 0;

  /// Nothing to step back to inside this screen.
  bool get _atStart => widget.code != null || (_unit == null && _order == null);

  ApiClient get _api => ref.read(apiProvider);

  @override
  void initState() {
    super.initState();
    _fromLoan = ref.read(sessionProvider).user?.can(Permissions.borrowIssue) ?? false;
    if (widget.code != null) WidgetsBinding.instance.addPostFrameCallback((_) => _run(() => _findUnit(widget.code!)));
  }

  @override
  void dispose() {
    _code.dispose();
    _description.dispose();
    super.dispose();
  }

  /// Runs a search, then applies the change it returns unless a newer search has started.
  Future<void> _run(Future<VoidCallback?> Function() work) async {
    final task = ++_task;
    setState(() {
      _loading = true;
      _error = null;
    });
    VoidCallback? apply;
    ApiException? error;
    try {
      apply = await work();
    } on ApiException catch (e) {
      error = e;
    }
    if (!mounted || task != _task) return;
    setState(() {
      _loading = false;
      _error = error;
      apply?.call();
    });
  }

  Future<Json> _lookup(String code) async {
    return await _api.get('/api/issue-reports/lookup', query: {'code': code}) as Json;
  }

  Future<BorrowRequest> _loadOrder(String id) async {
    return BorrowRequest(await _api.get('/api/borrow-requests/$id') as Json);
  }

  /// Starts an empty form: the photo and notes of another unit never carry over.
  void _startUnit(Json unit) {
    _unit = unit;
    _type = 'Damaged';
    _photo = null;
    _photoBytes = null;
    _replace = false;
    _description.clear();
  }

  Future<VoidCallback?> _findUnit(String code) async {
    final unit = await _lookup(code);
    final loanId = (unit['borrowContext'] as Json?)?['borrowRequestId'] as String?;
    final order = loanId == null ? null : await _loadOrder(loanId);
    return () {
      _order = order;
      if (order != null) {
        _fromLoan = true;
        showMessage(
          context,
          '${(unit['item'] as Json)['itemCode']} đang được mượn trong đơn #${order.requestCode}, '
          'nên ghi nhận theo đơn mượn này',
        );
      }
      _startUnit(unit);
    };
  }

  Future<VoidCallback?> _findLoans(String keyword) async {
    final pages = await Future.wait([
      for (final status in const ['Borrowing', 'Overdue'])
        _api.getPaged(
          '/api/borrow-requests',
          BorrowRequest.new,
          query: {'status': status, 'search': keyword, 'pickupOnly': true},
          size: 50,
        ),
    ]);
    final found = [for (final page in pages) ...page.items];
    if (found.length > 1) return () => _orders = found;
    if (found.length == 1) {
      final order = await _loadOrder(found.single.id);
      return () => _order = order;
    }

    final Json unit;
    try {
      unit = await _lookup(keyword);
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      throw ApiException('Không có đơn đang mượn hay thiết bị nào khớp "$keyword"');
    }
    final loanId = (unit['borrowContext'] as Json?)?['borrowRequestId'] as String?;
    if (loanId == null) {
      throw ApiException(
        '${(unit['item'] as Json)['itemCode']} đang nằm trong tủ, không có ai mượn. '
        'Chọn "Thiết bị trong tủ" để ghi nhận.',
      );
    }
    final order = await _loadOrder(loanId);
    return () {
      _order = order;
      _startUnit(unit);
    };
  }

  void _search() {
    final keyword = _code.text.trim();
    if (keyword.isEmpty) return;
    setState(() => _orders = const []);
    _run(() => _fromLoan ? _findLoans(keyword) : _findUnit(keyword));
  }

  Future<void> _scanCard() async {
    final task = ++_task;
    final code = await scanStudentCard(context, ref);
    if (code == null || !mounted || task != _task) return;
    _code.text = code;
    _search();
  }

  void _codeChanged() {
    _task++;
    setState(() {
      _orders = const [];
      _loading = false;
      _error = null;
    });
  }

  void _setMode(bool fromLoan) {
    _code.clear();
    _codeChanged();
    setState(() => _fromLoan = fromLoan);
  }

  /// One step back: form → loan items → search.
  void _back() {
    if (_atStart) return closePage(context);
    _task++;
    setState(() {
      _loading = false;
      _error = null;
      if (_unit != null) {
        _unit = null;
      } else {
        _order = null;
      }
    });
  }

  Future<void> _pick(ImageSource source) async {
    final file = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 85);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    setState(() {
      _photo = file;
      _photoBytes = bytes;
    });
  }

  Future<void> _submit() async {
    final unit = _unit;
    if (unit == null) return;
    if (!_lost && _photo == null) return showMessage(context, 'Chụp ảnh linh kiện bị hư trước', error: true);
    if (_description.text.trim().isEmpty) return showMessage(context, 'Nhập kết quả kiểm tra', error: true);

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
    final Json created;
    try {
      final form = FormData.fromMap({
        'componentItemId': item['componentItemId'],
        'issueType': _type,
        'description': _description.text.trim(),
        if (replace) 'replace': true,
        if (_photo != null) 'image': MultipartFile.fromBytes(_photoBytes!, filename: _photo!.name),
      });
      created = await _api.post('/api/issue-reports', body: form) as Json;
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e;
        });
      }
      return;
    }
    if (!mounted) return;
    if (created['status'] == 'Open') {
      showMessage(context, 'Đã gửi báo cáo, chờ nhân viên lab kiểm tra');
    } else if (!replace) {
      showMessage(context, 'Đã ghi nhận sự cố ${item['itemCode']}');
    } else if (created['replacementBorrowItemId'] != null) {
      await _offerReplacement(item, created['replacementBorrowItemId'] as String);
      if (!mounted) return;
    } else {
      showMessage(context, 'Đã ghi nhận sự cố, nhưng lab vừa hết thiết bị để đổi');
    }
    ref.invalidate(issuesProvider);
    if (widget.code != null) return closePage(context);

    setState(() {
      _saving = false;
      _unit = null;
    });
    final order = _order;
    if (order == null) {
      _code.clear();
    } else {
      await _run(() async {
        final fresh = await _loadOrder(order.id);
        return () => _order = fresh;
      });
    }
  }

  /// Right after recording, the lab can hand the replacement over here (pick the unit, take the photo)
  /// instead of opening the borrow request later.
  Future<void> _offerReplacement(Json item, String replacementLineId) async {
    final loanId = _borrow?['borrowRequestId'] as String?;
    final now = await confirmAction(
      context,
      'Đã ghi nhận sự cố ${item['itemCode']}. Đơn có thêm một thiết bị thay thế chờ giao. Giao ngay cho sinh viên?',
      confirm: 'Giao ngay',
      cancel: 'Để sau',
    );
    if (!now || loanId == null || !mounted) return;
    final request = await _loadOrder(loanId);
    final line = request.items.where((i) => i.id == replacementLineId).firstOrNull;
    if (line == null || !mounted) return;
    await Navigator.of(context).push(
      CupertinoPageRoute<bool>(builder: (_) => IssueReplacementScreen(request: request, line: line)),
    );
  }

  List<Widget> _findStep() {
    final canUseLoans = ref.watch(sessionProvider).user?.can(Permissions.borrowIssue) ?? false;
    return [
      if (canUseLoans) ...[
        CupertinoSlidingSegmentedControl<bool>(
          groupValue: _fromLoan,
          onValueChanged: (v) {
            if (v != null) _setMode(v);
          },
          children: const {
            true: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Từ đơn mượn')),
            false: Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Thiết bị trong tủ')),
          },
        ),
        const SizedBox(height: 14),
      ],
      Row(children: [
        Expanded(
          child: CupertinoSearchTextField(
            controller: _code,
            placeholder: _fromLoan ? 'MSSV, tên, mã đơn, mã thiết bị' : 'Mã thiết bị hoặc số sê-ri',
            style: AppText.body(),
            onChanged: (_) => _codeChanged(),
            onSubmitted: (_) => _search(),
          ),
        ),
        CupertinoButton(
          padding: const EdgeInsets.only(left: 12),
          onPressed: _loading ? null : _search,
          child: const Text('Tìm'),
        ),
      ]),
      if (_fromLoan) ...[
        const SizedBox(height: 12),
        GroupedSection(children: [
          GroupedRow(
            leading: const SettingsIcon(CupertinoIcons.person_crop_rectangle_fill, AppColors.indigo),
            title: 'Quét thẻ sinh viên',
            subtitle: 'Tìm đơn sinh viên đang mượn',
            titleColor: AppColors.primary,
            onTap: _loading ? null : _scanCard,
          ),
        ]),
      ],
      if (_loading)
        const Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator(radius: 13))
      else if (_orders.isNotEmpty) ...[
        const SectionCaption('Chọn đơn đang mượn'),
        GroupedSection(
          dividerIndent: 58,
          children: [
            for (final r in _orders)
              GroupedRow(
                leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
                title: '#${r.requestCode} · ${r.requesterName}',
                subtitle: [?r.projectTitle, 'Hạn ${formatDate(r.dueDate)}'].join(' · '),
                trailing: StatusBadge(r.displayStatus),
                onTap: () => _run(() async {
                  final order = await _loadOrder(r.id);
                  return () => _order = order;
                }),
              ),
          ],
        ),
      ] else if (_error == null)
        SectionFooter(
          _fromLoan
              ? 'Chỉ tìm trong các đơn đang mượn ở lab bạn phụ trách.'
              : 'Dùng cho thiết bị hỏng hoặc mất trong tủ, không gắn với đơn mượn nào.',
        ),
    ];
  }

  static bool _selectable(BorrowItem i) => i.status == 'Issued' && i.itemCode != null;

  List<Widget> _itemsStep(BorrowRequest order) {
    final lines = [...order.items.where(_selectable), ...order.items.where((i) => !_selectable(i))];
    final hasSelectable = order.items.any(_selectable);
    return [
      GroupedSection(children: [
        GroupedRow(
          leading: Avatar(name: order.requesterName, radius: 20),
          title: order.requesterName,
          subtitle: ['#${order.requestCode}', order.studentCode, order.classCode, order.projectTitle]
              .whereType<String>()
              .join(' · '),
        ),
        ValueRow('Hạn trả', formatDate(order.dueDate), color: order.isOverdue ? AppColors.danger : null),
      ]),
      SectionCaption(hasSelectable ? 'Chọn món bị hư' : 'Đơn không còn thiết bị nào đang mượn'),
      if (_loading)
        const Padding(padding: EdgeInsets.all(24), child: CupertinoActivityIndicator(radius: 13))
      else
        GroupedSection(
          dividerIndent: 58,
          children: [
            for (final i in lines)
              GroupedRow(
                leading: SettingsIcon(
                  CupertinoIcons.cube_box_fill,
                  _selectable(i) ? AppColors.primary : const Color(0xFFC7C7CC),
                ),
                title: i.componentName,
                titleColor: _selectable(i) ? null : AppColors.textMuted,
                subtitle: [
                  if (i.isConsumable) '${i.quantity} ${i.unit}' else i.itemCode ?? i.componentCode,
                  if (i.serialNumber != null) 'Số sê-ri ${i.serialNumber}',
                ].join(' · '),
                trailing: StatusBadge(
                  i.isConsumable && i.status == 'Issued'
                      ? 'Vật tư tiêu hao'
                      : i.status == 'Pending'
                          ? 'Chờ giao'
                          : i.status,
                ),
                onTap: _selectable(i)
                    ? () => _run(() async {
                          final unit = await _lookup(i.itemCode!);
                          return () => _startUnit(unit);
                        })
                    : null,
              ),
          ],
        ),
      const SectionFooter('Đối chiếu mã trên thiết bị. Món đã trả, đã ghi nhận và vật tư tiêu hao không chọn được.'),
    ];
  }

  Widget _photoBox() {
    final bytes = _photoBytes;
    if (bytes == null) {
      return GroupedSection(
        dividerIndent: 58,
        children: [
          GroupedRow(
            leading: const SettingsIcon(CupertinoIcons.camera_fill, AppColors.primary),
            title: 'Chụp ảnh linh kiện',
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
      );
    }
    return GroupedSection(
      dividerIndent: 0,
      children: [
        Image.memory(
          bytes,
          height: 220,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox(height: 80, child: Center(child: Icon(CupertinoIcons.photo))),
        ),
        CupertinoButton(
          onPressed: _saving
              ? null
              : () => setState(() {
                    _photo = null;
                    _photoBytes = null;
                  }),
          child: const Text('Đổi ảnh khác'),
        ),
      ],
    );
  }

  List<Widget> _formStep(Json unit) {
    final item = unit['item'] as Json;
    final borrow = _borrow;
    return [
      GroupedSection(children: [
        GroupedRow(
          leading: const SettingsIcon(CupertinoIcons.cube_box_fill, AppColors.primary),
          title: item['componentName'] as String? ?? '',
          subtitle: [
            item['itemCode'] as String,
            if (item['serialNumber'] != null) 'Số sê-ri ${item['serialNumber']}',
            if (item['roomCode'] != null) '${item['roomCode']}',
            if (item['cabinetCode'] != null) 'Tủ ${item['cabinetCode']}',
          ].join(' · '),
          trailing: StatusBadge(item['status'] as String),
        ),
        if (borrow != null) ...[
          ValueRow(
            'Người mượn',
            [borrow['requesterFullName'], borrow['requesterStudentCode']].whereType<String>().join(' · '),
          ),
          ValueRow('Đơn mượn', '#${borrow['borrowRequestCode']}'),
        ],
      ]),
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
      SectionCaption(_lost ? 'Ảnh (không bắt buộc)' : 'Ảnh linh kiện bị hư (bắt buộc)'),
      _photoBox(),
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
      if (_canReplace) ...[
        const SizedBox(height: 16),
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
    final order = _order;
    final error = _error;
    return PopScope(
      canPop: _atStart,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _saving ? null : _back),
          title: const Text('Ghi nhận sự cố'),
        ),
        bottomNavigationBar: unit == null
            ? null
            : BottomActions([
                FilledButton(
                  onPressed: _saving ? null : _submit,
                  child: Text(_final ? 'Ghi nhận' : 'Gửi báo cáo'),
                ),
              ]),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            if (unit != null)
              ..._formStep(unit)
            else if (order != null)
              ..._itemsStep(order)
            else
              ..._findStep(),
            if (error != null) ...[
              const SizedBox(height: 12),
              Text(
                error.errors.isEmpty ? error.message : error.errors.values.expand((e) => e).join('\n'),
                style: AppText.subhead(color: AppColors.danger),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
