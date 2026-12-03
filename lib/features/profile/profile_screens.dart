import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/current_user.dart';
import '../../core/auth/session.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';
import '../auth/password_reset_screens.dart';

/// Profile tab laid out like iOS Settings: an Apple ID style card, settings rows and Sign Out.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final sure = await showCupertinoModalPopup<bool>(
      context: context,
      builder: (sheet) => CupertinoActionSheet(
        message: const Text('Bạn sẽ cần đăng nhập lại để dùng SmartLabKit trên thiết bị này.'),
        actions: [
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(sheet, true),
            child: const Text('Đăng xuất'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.pop(sheet, false),
          child: const Text('Huỷ'),
        ),
      ),
    );
    if (sure == true) ref.read(sessionProvider.notifier).logout();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionProvider).user!;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            GroupedSection(
              children: [
                InkWell(
                  onTap: () => context.push('/profile/edit'),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                    child: Row(
                      children: [
                        Avatar(name: user.fullName, url: user.avatarUrl, radius: 30),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(user.fullName, style: AppText.title()),
                              const SizedBox(height: 2),
                              Text(user.email, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.footnote()),
                            ],
                          ),
                        ),
                        const Icon(CupertinoIcons.chevron_forward, size: 17, color: Color(0xFFC4C4C7)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            GroupedSection(
              dividerIndent: 58,
              children: [
                GroupedRow(
                  leading: const SettingsIcon(CupertinoIcons.person_fill, AppColors.primary),
                  title: 'Thông tin cá nhân',
                  onTap: () => context.push('/profile/edit'),
                ),
                GroupedRow(
                  leading: const SettingsIcon(CupertinoIcons.lock_fill, AppColors.neutral),
                  title: 'Mật khẩu và bảo mật',
                  onTap: () => context.push('/profile/password'),
                ),
                GroupedRow(
                  leading: const SettingsIcon(CupertinoIcons.bell_fill, AppColors.danger),
                  title: 'Thông báo',
                  onTap: () => context.push('/notifications'),
                ),
              ],
            ),
            if (user.can(Permissions.componentManage) && user.area != AppArea.inventory) ...[
              const SectionCaption('Kho'),
              GroupedSection(
                children: [
                  GroupedRow(
                    leading: const SettingsIcon(CupertinoIcons.photo_fill_on_rectangle_fill, AppColors.success),
                    title: 'Linh kiện',
                    subtitle: 'Ảnh và thông tin linh kiện',
                    onTap: () => context.push('/manage/components'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 24),
            GroupedSection(
              children: [
                if (user.studentCode != null) _CenteredValueRow('Mã sinh viên', user.studentCode!),
                _CenteredValueRow('Vai trò', user.roleLabel),
              ],
            ),
            const SizedBox(height: 24),
            GroupedSection(
              children: [
                InkWell(
                  onTap: () => _signOut(context, ref),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    child: Center(
                      child: Text('Đăng xuất', style: AppText.body(color: AppColors.danger)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Small pill with a label (kept for screens that show a role or tag).
class StatusChip extends StatelessWidget {
  const StatusChip(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: AppColors.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: AppText.footnote(color: AppColors.primary, weight: FontWeight.w600),
      ),
    );
  }
}

/// Label on the left, value in the middle of the row, in line with Sign Out below it.
class _CenteredValueRow extends StatelessWidget {
  const _CenteredValueRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(alignment: Alignment.centerLeft, child: Text(label, style: AppText.body())),
          Text(value, textAlign: TextAlign.center, style: AppText.body(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

/// Form row like iOS Contacts: fixed label on the left, borderless field on the right.
class _FieldRow extends StatelessWidget {
  const _FieldRow({
    required this.label,
    required this.controller,
    this.hint,
    this.keyboardType,
    this.obscure = false,
    this.validator,
    this.errorText,
    this.onChanged,
    this.autofocus = false,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboardType;
  final bool obscure;
  final FormFieldValidator<String>? validator;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 112,
            child: Padding(
              padding: const EdgeInsets.only(top: 13),
              child: Text(label, style: AppText.body()),
            ),
          ),
          Expanded(
            child: TextFormField(
              controller: controller,
              autofocus: autofocus,
              obscureText: obscure,
              keyboardType: keyboardType,
              validator: validator,
              onChanged: onChanged,
              style: AppText.body(),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: AppText.body(color: const Color(0xFFC4C4C6)),
                errorText: errorText,
                errorStyle: AppText.footnote(color: AppColors.danger),
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 13),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Save button for the navigation bar.
Widget _saveAction({required bool saving, required VoidCallback? onPressed}) => CupertinoButton(
  padding: const EdgeInsets.only(left: 8, right: 16),
  onPressed: saving ? null : onPressed,
  child: saving
      ? const CupertinoActivityIndicator()
      : Text('Lưu', style: AppText.headline(color: onPressed == null ? const Color(0xFFC4C4C7) : AppColors.primary)),
);

Widget _errorBanner(String message) => Container(
  margin: const EdgeInsets.only(bottom: 16),
  padding: const EdgeInsets.all(12),
  decoration: BoxDecoration(
    color: AppColors.danger.withValues(alpha: 0.1),
    borderRadius: BorderRadius.circular(AppRadius.md),
  ),
  child: Text(message, style: AppText.subhead(color: AppColors.danger)),
);

class EditProfileScreen extends ConsumerStatefulWidget {
  const EditProfileScreen({super.key});

  @override
  ConsumerState<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends ConsumerState<EditProfileScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _fullName;
  late final TextEditingController _phone;
  String? _avatarUrl;
  bool _saving = false;
  bool _uploading = false;
  ApiException? _error;

  @override
  void initState() {
    super.initState();
    final user = ref.read(sessionProvider).user!;
    _fullName = TextEditingController(text: user.fullName);
    _phone = TextEditingController(text: user.phoneNumber ?? '');
    _avatarUrl = user.avatarUrl;
  }

  @override
  void dispose() {
    _fullName.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _pickAvatar(ImageSource source) async {
    final file = await ImagePicker().pickImage(source: source, maxWidth: 800, maxHeight: 800, imageQuality: 85);
    if (file == null || !mounted) return;
    setState(() => _uploading = true);
    await runAction(context, () async {
      final form = FormData.fromMap({'file': MultipartFile.fromBytes(await file.readAsBytes(), filename: file.name)});
      final data = await ref.read(apiProvider).post('/api/auth/me/avatar', body: form);
      final user = CurrentUser.fromJson(data as Map<String, dynamic>);
      ref.read(sessionProvider.notifier).updateUser(user);
      setState(() => _avatarUrl = user.avatarUrl);
    }, success: 'Đã cập nhật ảnh đại diện');
    if (mounted) setState(() => _uploading = false);
  }

  void _showAvatarOptions() {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheet) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(sheet);
              _pickAvatar(ImageSource.gallery);
            },
            child: const Text('Chọn ảnh'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(sheet);
              _pickAvatar(ImageSource.camera);
            },
            child: const Text('Chụp ảnh'),
          ),
          if (_avatarUrl != null)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.pop(sheet);
                setState(() => _avatarUrl = null);
              },
              child: const Text('Xóa ảnh'),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(onPressed: () => Navigator.pop(sheet), child: const Text('Huỷ')),
      ),
    );
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final data = await ref
          .read(apiProvider)
          .put(
            '/api/auth/me',
            body: {
              'fullName': _fullName.text.trim(),
              'phoneNumber': _phone.text.trim().isEmpty ? null : _phone.text.trim(),
              'avatarUrl': _avatarUrl,
            },
          );
      ref.read(sessionProvider.notifier).updateUser(CurrentUser.fromJson(data as Map<String, dynamic>));
      if (!mounted) return;
      showMessage(context, 'Cập nhật thông tin thành công');
      closePage(context);
    } on ApiException catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionProvider).user!;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Thông tin cá nhân'),
        actions: [_saveAction(saving: _saving, onPressed: _save)],
      ),
      body: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            if (_error != null && _error!.errors.isEmpty) _errorBanner(_error!.message),
            Center(
              child: GestureDetector(
                onTap: _uploading ? null : _showAvatarOptions,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Avatar(name: user.fullName, url: _avatarUrl, radius: 48),
                    if (_uploading) const CupertinoActivityIndicator(color: Colors.white, radius: 12),
                  ],
                ),
              ),
            ),
            Center(
              child: CupertinoButton(
                onPressed: _uploading ? null : _showAvatarOptions,
                child: Text('Sửa ảnh', style: AppText.body(color: AppColors.primary)),
              ),
            ),
            GroupedSection(
              children: [
                _FieldRow(
                  label: 'Tên',
                  controller: _fullName,
                  hint: 'Họ và tên',
                  errorText: _error?.fieldError('fullName'),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Vui lòng nhập họ và tên' : null,
                ),
                _FieldRow(
                  label: 'Điện thoại',
                  controller: _phone,
                  hint: 'Không bắt buộc',
                  keyboardType: TextInputType.phone,
                  errorText: _error?.fieldError('phoneNumber'),
                  validator: (v) {
                    final value = (v ?? '').trim();
                    if (value.isEmpty) return null;
                    return RegExp(r'^\+?[0-9]{8,14}$').hasMatch(value) ? null : 'Số điện thoại chỉ gồm 8–14 chữ số, có thể có dấu + ở đầu';
                  },
                ),
              ],
            ),
            const SectionFooter('Ảnh JPG, PNG hoặc WEBP dưới 5 MB.'),
            const SizedBox(height: 20),
            GroupedSection(
              children: [
                if (user.studentCode != null) ValueRow('Mã sinh viên', user.studentCode!),
                ValueRow('Email', user.email),
              ],
            ),
            const SectionFooter('Liên hệ quản trị lab để đổi các thông tin này.'),
          ],
        ),
      ),
    );
  }
}

class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({super.key});

  @override
  ConsumerState<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  ApiException? _error;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final forced = ref.read(sessionProvider).user?.mustChangePassword == true;
    try {
      await ref.read(sessionProvider.notifier).changePassword(_current.text, _new.text);
      if (!mounted) return;
      showMessage(context, 'Đổi mật khẩu thành công');
      if (forced) {
        context.go('/');
      } else {
        closePage(context);
      }
    } on ApiException catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final forced = ref.watch(sessionProvider).user?.mustChangePassword == true;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Đổi mật khẩu'),
        automaticallyImplyLeading: !forced,
        leading: forced
            ? CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: () => ref.read(sessionProvider.notifier).logout(),
                child: Text('Đăng xuất', style: AppText.body(color: AppColors.primary)),
              )
            : null,
        leadingWidth: forced ? 100 : null,
        actions: [_saveAction(saving: _saving, onPressed: _save)],
      ),
      body: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            if (forced)
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Text('Bạn đang dùng mật khẩu tạm do Admin cấp. Hãy đặt mật khẩu mới của riêng bạn để tiếp tục.'),
              ),
            if (_error != null && _error!.errors.isEmpty) _errorBanner(_error!.message),
            GroupedSection(
              children: [
                _FieldRow(
                  label: forced ? 'Mật khẩu tạm' : 'Hiện tại',
                  controller: _current,
                  hint: 'Bắt buộc',
                  obscure: true,
                  autofocus: true,
                  errorText: _error?.fieldError('currentPassword'),
                  validator: (v) => (v == null || v.isEmpty) ? 'Nhập mật khẩu hiện tại' : null,
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: CupertinoButton(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                minimumSize: const Size(0, 0),
                onPressed: () => context.push('/forgot-password'),
                child: Text('Quên mật khẩu?', style: AppText.footnote(color: AppColors.primary)),
              ),
            ),
            const SizedBox(height: 20),
            GroupedSection(
              children: [
                _FieldRow(
                  label: 'Mới',
                  controller: _new,
                  hint: 'Mật khẩu mới',
                  obscure: true,
                  onChanged: (_) => setState(() {}),
                  errorText: _error?.fieldError('newPassword'),
                  validator: validateNewPassword,
                ),
                _FieldRow(
                  label: 'Nhập lại',
                  controller: _confirm,
                  hint: 'Nhập lại mật khẩu mới',
                  obscure: true,
                  validator: (v) => v == _new.text ? null : 'Mật khẩu xác nhận không khớp',
                ),
              ],
            ),
            Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: PasswordRules(_new.text)),
            const SectionFooter('Các thiết bị khác sẽ bị đăng xuất sau khi đổi mật khẩu.'),
          ],
        ),
      ),
    );
  }
}
