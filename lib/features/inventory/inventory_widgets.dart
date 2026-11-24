import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/models.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../staff/staff_pickers.dart';

/// Labeled text input of the inventory forms.
class LabeledField extends StatelessWidget {
  const LabeledField(this.label, this.controller,
      {super.key, this.hint, this.maxLines = 1, this.digitsOnly = false, this.onChanged});

  final String label;
  final TextEditingController controller;
  final String? hint;
  final int maxLines;

  /// Whole numbers only. Prices are in đồng, and a typed "1.250" must not be read as 1,25.
  final bool digitsOnly;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCaption(label),
        TextField(
          controller: controller,
          maxLines: maxLines,
          keyboardType: digitsOnly ? TextInputType.number : null,
          inputFormatters: digitsOnly ? [FilteringTextInputFormatter.digitsOnly] : null,
          textCapitalization: digitsOnly ? TextCapitalization.none : TextCapitalization.sentences,
          style: AppText.body(),
          decoration: InputDecoration(hintText: hint),
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// App bar button of a form page; spinner while saving.
List<Widget> saveAction({required bool saving, required VoidCallback onPressed, String label = 'Lưu'}) => [
      CupertinoButton(
        padding: const EdgeInsets.only(right: 16, left: 8),
        onPressed: saving ? null : onPressed,
        child: saving ? const CupertinoActivityIndicator() : Text(label, style: AppText.headline(color: AppColors.primary)),
      ),
    ];

/// Server (or form) error under a form, with the per-field messages when there are any.
class ErrorBanner extends StatelessWidget {
  const ErrorBanner(this.error, {super.key});

  final ApiException? error;

  @override
  Widget build(BuildContext context) {
    final e = error;
    if (e == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(
        e.errors.isEmpty ? e.message : e.errors.values.expand((m) => m).join('\n'),
        style: AppText.subhead(color: AppColors.danger),
      ),
    );
  }
}

/// Row of equally wide stat tiles.
class TileRow extends StatelessWidget {
  const TileRow(this.tiles, {super.key});

  final List<StatTile> tiles;

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      for (var i = 0; i < tiles.length; i++) ...[
        if (i > 0) const SizedBox(width: 12),
        Expanded(child: tiles[i]),
      ],
    ]);
  }
}

/// White stat tile: colored icon, big number, label.
class StatTile extends StatelessWidget {
  const StatTile(this.label, this.value, this.icon, this.color, {super.key, this.onTap});

  final String label;
  final String value;
  final IconData icon;
  final Color color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppRadius.md),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsIcon(icon, color, size: 28),
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value, maxLines: 1, style: AppText.largeTitle()),
              ),
              const SizedBox(height: 2),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.subhead()),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lab first, then one of its cabinets.
Future<Json?> pickRoomCabinet(BuildContext context, WidgetRef ref, {String title = 'Chọn tủ'}) async {
  final List<Json> rooms;
  try {
    rooms = await ref.read(apiProvider).getList('/api/lab-rooms', (j) => j);
  } on ApiException catch (e) {
    if (context.mounted) showMessage(context, e.message, error: true);
    return null;
  }
  if (!context.mounted) return null;
  final room = await pickOption<Json>(
    context,
    title: 'Chọn lab',
    options: [for (final r in rooms) SheetOption('${r['roomCode']} · ${r['roomName']}', r)],
  );
  if (room == null || !context.mounted) return null;
  return pickCabinet(context, room['roomId'] as String, title: title);
}
