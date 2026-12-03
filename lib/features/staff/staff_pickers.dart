import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';

/// Cabinets of one lab room (`GET /api/cabinets?roomId=`).
final roomCabinetsProvider = FutureProvider.autoDispose.family<List<Json>, String>((ref, roomId) async {
  final page = await ref.watch(apiProvider).getPaged('/api/cabinets', (j) => j, query: {'roomId': roomId}, size: 100);
  return page.items;
});

/// Available units of a component inside one lab room.
final availableUnitsProvider = FutureProvider.autoDispose.family<List<Json>, ({String componentId, String roomId})>((
  ref,
  q,
) async {
  final api = ref.watch(apiProvider);
  final cabinets = await ref.watch(roomCabinetsProvider(q.roomId).future);
  final cabinetIds = cabinets.map((c) => c['cabinetId']).toSet();
  final units = <Json>[];
  for (var page = 1; ; page++) {
    final batch = await api.getPaged(
      '/api/component-items',
      (j) => j,
      query: {'componentId': q.componentId, 'roomId': q.roomId, 'status': 'Available'},
      page: page,
      size: 100,
    );
    units.addAll(batch.items);
    if (!batch.hasNext) break;
  }
  return units.where((i) => cabinetIds.contains(i['cabinetId'])).toList();
});

/// Active cabinets of [roomId] that hold, or once held, [componentIds]: the ones matching the most components
/// first, then the fullest. A stock row at 0 is a cabinet that was emptied, so [holdsNow] is false for it.
Future<List<({Json cabinet, bool holdsNow})>> suggestConsumableCabinets(
  WidgetRef ref,
  String roomId,
  Iterable<String> componentIds,
) async {
  final api = ref.read(apiProvider);
  final cabinets = await api.getPaged(
    '/api/cabinets',
    (j) => j,
    query: {'roomId': roomId, 'status': 'Active'},
    size: 100,
  );
  final stocks = await Future.wait([
    for (final id in componentIds)
      api.getPaged(
        '/api/consumable-stocks',
        (j) => j,
        query: {'componentId': id, 'roomId': roomId, 'includeEmpty': true},
        size: 100,
      ),
  ]);

  final matches = <String, int>{};
  final totals = <String, int>{};
  for (final page in stocks) {
    for (final stock in page.items) {
      final id = stock['cabinetId'] as String;
      final quantity = stock['quantity'] as int;
      totals[id] = (totals[id] ?? 0) + quantity;
      if (quantity > 0) matches[id] = (matches[id] ?? 0) + 1;
    }
  }

  int score(Json c, Map<String, int> values) => values[c['cabinetId']] ?? 0;
  final found = cabinets.items.where((c) => totals.containsKey(c['cabinetId'])).toList()
    ..sort((a, b) {
      final byMatches = score(b, matches).compareTo(score(a, matches));
      return byMatches != 0 ? byMatches : score(b, totals).compareTo(score(a, totals));
    });
  return [for (final c in found) (cabinet: c, holdsNow: score(c, matches) > 0)];
}

/// Picks a cabinet of [roomId]. Cabinets in [hints] (cabinet id to note) are listed first, in that order.
Future<Json?> pickCabinet(
  BuildContext context,
  String roomId, {
  String title = 'Chọn tủ',
  Map<String, String> hints = const {},
}) async {
  final List<Json> cabinets;
  try {
    cabinets = await ProviderScope.containerOf(context, listen: false).read(roomCabinetsProvider(roomId).future);
  } on Object catch (e) {
    if (context.mounted) showMessage(context, e.toString(), error: true);
    return null;
  }
  if (!context.mounted) return null;
  if (cabinets.isEmpty) {
    showMessage(context, 'Lab này chưa có tủ nào', error: true);
    return null;
  }
  final ordered = [
    for (final id in hints.keys) ...cabinets.where((c) => c['cabinetId'] == id),
    ...cabinets.where((c) => !hints.containsKey(c['cabinetId'])),
  ];
  return pickOption<Json>(
    context,
    title: title,
    options: [
      for (final c in ordered)
        SheetOption(
          '${c['cabinetCode']} – ${c['cabinetName']}${hints.containsKey(c['cabinetId']) ? '\n${hints[c['cabinetId']]}' : ''}',
          c,
        ),
    ],
  );
}

/// Lets staff choose exactly [count] available units of a component in [roomId].
Future<List<Json>?> pickUnits(
  BuildContext context, {
  required String componentId,
  required String componentName,
  required String roomId,
  required int count,
}) {
  return showModalBottomSheet<List<Json>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.background,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(12))),
    builder: (context) =>
        _UnitPicker(componentId: componentId, componentName: componentName, roomId: roomId, count: count),
  );
}

class _UnitPicker extends ConsumerStatefulWidget {
  const _UnitPicker({
    required this.componentId,
    required this.componentName,
    required this.roomId,
    required this.count,
  });

  final String componentId;
  final String componentName;
  final String roomId;
  final int count;

  @override
  ConsumerState<_UnitPicker> createState() => _UnitPickerState();
}

class _UnitPickerState extends ConsumerState<_UnitPicker> {
  final _selected = <String, Json>{};
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(availableUnitsProvider((componentId: widget.componentId, roomId: widget.roomId)));
    final done = _selected.length == widget.count;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      builder: (context, controller) => Column(
        children: [
          // iOS sheet header: Cancel · title · Done.
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Row(
              children: [
                CupertinoButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('Hủy', style: AppText.body(color: AppColors.primary)),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        widget.componentName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppText.headline(),
                      ),
                      Text('Đã chọn ${_selected.length}/${widget.count}', style: AppText.footnote()),
                    ],
                  ),
                ),
                CupertinoButton(
                  onPressed: done ? () => Navigator.pop(context, _selected.values.toList()) : null,
                  child: Text(
                    'Xong',
                    style: AppText.headline(color: done ? AppColors.primary : AppColors.textMuted),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: CupertinoSearchTextField(
              placeholder: 'Mã thiết bị hoặc serial',
              style: AppText.body(),
              onChanged: (v) => setState(() => _filter = v.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: value.when(
              // Keep showing the current data while a realtime change reloads it in the background.
              skipLoadingOnReload: true,
              loading: () => const Center(child: CupertinoActivityIndicator(radius: 13)),
              error: (e, _) => ErrorView(e),
              data: (units) {
                final shown = units.where((u) {
                  if (_filter.isEmpty) return true;
                  final code = (u['itemCode'] as String).toLowerCase();
                  final serial = ((u['serialNumber'] as String?) ?? '').toLowerCase();
                  return code.contains(_filter) || serial.contains(_filter);
                }).toList();
                if (shown.isEmpty) return const EmptyView('Không có thiết bị sẵn có trong lab này');
                return ListView(
                  controller: controller,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  children: [
                    GroupedSection(
                      dividerIndent: 52,
                      children: [
                        for (final u in shown)
                          () {
                            final id = u['itemId'] as String;
                            final checked = _selected.containsKey(id);
                            return GroupedRow(
                              leading: Icon(
                                checked ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
                                color: checked ? AppColors.primary : const Color(0xFFC7C7CC),
                                size: 24,
                              ),
                              title: u['itemCode'] as String,
                              subtitle: [
                                if (u['serialNumber'] != null) 'Số sê-ri ${u['serialNumber']}',
                                'Tủ ${u['cabinetCode']}',
                                if (u['hardwareVersion'] != null) 'v${u['hardwareVersion']}',
                              ].join(' · '),
                              chevron: false,
                              onTap: () => setState(() {
                                if (checked) {
                                  _selected.remove(id);
                                } else if (_selected.length < widget.count) {
                                  _selected[id] = u;
                                }
                              }),
                            );
                          }(),
                      ],
                    ),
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

/// Takes a handover photo (student card for Issue, items for Return) and uploads it to the request.
/// Returns the created `HandoverPhotoResponse`, with what the AI read (card and components for Issue, components for Return).
/// [returnSlipId] makes the AI check only the lines of that return slip; [skipAi] is for a damaged unit's own photo.
Future<HandoverPhoto?> takeHandoverPhoto(
  BuildContext context,
  WidgetRef ref, {
  required String requestId,
  required String photoType,
  String? returnSlipId,
  bool skipAi = false,
}) async {
  final file = await _pickPhoto(context);
  if (file == null || !context.mounted) return null;
  HandoverPhoto? photo;
  var message = 'Đang tải ảnh lên, AI đang kiểm tra linh kiện trả lại...';
  if (skipAi) {
    message = 'Đang tải ảnh lên...';
  } else if (photoType == 'Issue') {
    message = 'Đang tải ảnh lên, AI đang kiểm tra thẻ sinh viên và linh kiện...';
  }
  await _withProgress(context, message, () async {
    await runAction(context, () async {
      final form = FormData.fromMap({
        'file': MultipartFile.fromBytes(await file.readAsBytes(), filename: file.name),
        'photoType': photoType,
        'returnSlipId': ?returnSlipId,
        if (skipAi) 'skipAi': 'true',
      });
      photo = HandoverPhoto(
        await ref.read(apiProvider).post('/api/borrow-requests/$requestId/photos', body: form) as Json,
      );
    });
  });
  return photo;
}

/// Covers the screen with a spinner and [message] while [action] runs (upload plus AI reading takes a few seconds),
/// so the staff know the photo is being checked and do not tap again.
Future<void> _withProgress(BuildContext context, String message, Future<void> Function() action) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  showCupertinoDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: CupertinoAlertDialog(
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CupertinoActivityIndicator(radius: 14),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center, style: AppText.subhead(color: AppColors.label)),
            ],
          ),
        ),
      ),
    ),
  );
  try {
    await action();
  } finally {
    navigator.pop();
  }
}

/// Takes a handover photo off the request (the server refuses one already used for a hand-over). True when it is gone.
Future<bool> removeHandoverPhoto(BuildContext context, WidgetRef ref, {required String requestId, required HandoverPhoto photo}) {
  return runAction(context, () async {
    await ref.read(apiProvider).delete('/api/borrow-requests/$requestId/photos/${photo.id}');
  });
}

/// Camera or library, sized for an upload.
Future<XFile?> _pickPhoto(BuildContext context) async {
  final source = await pickOption<ImageSource>(
    context,
    options: const [
      SheetOption('Chụp ảnh', ImageSource.camera),
      SheetOption('Chọn từ thư viện', ImageSource.gallery),
    ],
  );
  if (source == null) return null;
  return ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 85);
}

/// Student code read from a card photo by the AI, or null with a message saying to type it.
Future<String?> scanStudentCard(BuildContext context, WidgetRef ref) async {
  final file = await _pickPhoto(context);
  if (file == null || !context.mounted) return null;
  Json? reading;
  await _withProgress(context, 'AI đang đọc thẻ sinh viên...', () async {
    await runAction(context, () async {
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(await file.readAsBytes(), filename: file.name),
    });
    reading = await ref.read(apiProvider).post('/api/borrow-requests/read-student-card', body: form) as Json;
    });
  });
  final result = reading;
  if (result == null || !context.mounted) return null;
  final code = result['studentCode'] as String?;
  if (code != null) return code;
  showMessage(
    context,
    result['aiAvailable'] == true ? 'Không đọc được MSSV trên ảnh, hãy nhập tay' : 'AI đang lỗi, hãy nhập MSSV',
    error: true,
  );
  return null;
}

class PhotoResultCard extends StatelessWidget {
  const PhotoResultCard(this.photo, {super.key, this.onRetake, this.onRemove});

  final HandoverPhoto photo;
  final VoidCallback? onRetake;

  /// The ✕ on the photo: drops it so the staff take a new one.
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              Image.network(photo.photoUrl, height: 180, width: double.infinity, fit: BoxFit.cover),
              if (onRemove != null)
                Positioned(
                  top: 8,
                  right: 8,
                  child: GestureDetector(
                    onTap: onRemove,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(color: Color(0x99000000), shape: BoxShape.circle),
                      child: const Icon(CupertinoIcons.xmark, color: Colors.white, size: 18),
                    ),
                  ),
                ),
            ],
          ),
          GroupedRow(
            title: photo.photoType == 'Issue' ? 'Ảnh giao linh kiện' : 'Ảnh nhận trả',
            trailing: photo.aiResult == null ? null : StatusBadge(photo.aiResult!),
          ),
          if (photo.aiDetail != null) _AiCheck(photo.aiDetail!, photo.aiResult, showCard: photo.photoType == 'Issue'),
          if (onRetake != null) ...[
            const Divider(indent: 16, height: 0.5),
            CupertinoButton(
              onPressed: onRetake,
              child: Text('Chụp lại', style: AppText.body(color: AppColors.primary)),
            ),
          ],
        ],
      ),
    );
  }
}

/// What the AI read in a handover photo: the student card (Issue photos only), then each component with what it saw.
/// Only a hint for the staff: it never blocks the hand-over or the return.
class _AiCheck extends StatelessWidget {
  const _AiCheck(this.detail, this.aiResult, {this.showCard = true});

  final Json detail;
  final String? aiResult;

  /// Return photos are checked for components only, so they have no student-card line.
  final bool showCard;

  @override
  Widget build(BuildContext context) {
    if (detail['aiAvailable'] != true) {
      var hint = 'Hãy tự đối chiếu linh kiện';
      if (showCard) hint = 'Hãy tự đối chiếu thẻ và linh kiện';
      return _AiLine(
        icon: CupertinoIcons.exclamationmark_triangle_fill,
        color: AppColors.warning,
        title: 'AI chưa đọc được ảnh',
        subtitle: hint,
      );
    }

    final read = [detail['fullName'], detail['studentCode']].whereType<String>().where((v) => v.isNotEmpty).join(' · ');
    final expected = detail['expectedStudentCode'] as String?;
    final cardOk = aiResult == 'Match';
    String cardText;
    if (detail['isStudentCard'] != true) {
      cardText = 'Không thấy thẻ sinh viên trong ảnh';
    } else if (read.isEmpty) {
      cardText = 'Không đọc được tên và MSSV';
    } else {
      cardText = read;
    }
    if (!cardOk && expected != null && expected.isNotEmpty) cardText = '$cardText\nMSSV của đơn: $expected';

    final components = (detail['components'] as List? ?? []).whereType<Json>().toList();
    final others = (detail['otherComponents'] as List? ?? []).whereType<String>().toList();
    final matched = components.where((c) => c['matches'] == true).length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showCard)
            _AiLine(
              icon: cardOk ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.xmark_circle_fill,
              color: cardOk ? AppColors.success : AppColors.danger,
              title: 'Thẻ sinh viên',
              subtitle: cardText,
            ),
          if (components.isNotEmpty) ...[
            if (showCard) const SizedBox(height: 10),
            Text('Linh kiện AI thấy: $matched/${components.length} món khớp',
                style: AppText.footnote(weight: FontWeight.w600)),
            const SizedBox(height: 4),
            for (final c in components) _componentLine(c),
          ],
          if (others.isNotEmpty)
            _AiLine(
              icon: CupertinoIcons.info_circle_fill,
              color: AppColors.neutral,
              title: 'Ngoài đơn',
              subtitle: others.join(', '),
            ),
        ],
      ),
    );
  }

  Widget _componentLine(Json c) {
    final ok = c['matches'] == true;
    String trailing;
    if (c['trackingType'] == 'CONSUMABLE') {
      trailing = ok ? 'Có' : 'Không thấy';
    } else {
      trailing = '${c['seen']}/${c['expected']}';
    }
    return _AiLine(
      icon: ok ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.exclamationmark_circle_fill,
      color: ok ? AppColors.success : AppColors.warning,
      title: c['componentName'] as String? ?? '',
      trailing: trailing,
    );
  }
}

class _AiLine extends StatelessWidget {
  const _AiLine({required this.icon, required this.color, required this.title, this.subtitle, this.trailing});

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, color: color, size: 18)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.subhead(color: AppColors.label)),
                if (subtitle != null) Text(subtitle!, style: AppText.footnote()),
              ],
            ),
          ),
          if (trailing != null) Text(trailing!, style: AppText.subhead(color: color)),
        ],
      ),
    );
  }
}
