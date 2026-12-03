import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/session.dart';
import '../../core/theme.dart';
import '../../core/widgets/common.dart';

/// Same rules as the backend validator: 8–72 chars, an uppercase, a lowercase and a digit.
String? validateNewPassword(String? value) {
  final v = value ?? '';
  if (v.length < 8) return 'Mật khẩu tối thiểu 8 ký tự';
  if (v.length > 72) return 'Mật khẩu tối đa 72 ký tự';
  if (!RegExp('[A-Z]').hasMatch(v)) return 'Mật khẩu phải có ít nhất 1 chữ hoa';
  if (!RegExp('[a-z]').hasMatch(v)) return 'Mật khẩu phải có ít nhất 1 chữ thường';
  if (!RegExp('[0-9]').hasMatch(v)) return 'Mật khẩu phải có ít nhất 1 chữ số';
  return null;
}

class PasswordRules extends StatelessWidget {
  const PasswordRules(this.password, {super.key});

  final String password;

  @override
  Widget build(BuildContext context) {
    Widget rule(String text, bool ok) => Row(
          children: [
            Icon(ok ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
                size: 16, color: ok ? AppColors.success : AppColors.textMuted),
            const SizedBox(width: 6),
            Text(text, style: TextStyle(fontSize: 13, color: ok ? AppColors.success : AppColors.textMuted)),
          ],
        );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 16,
        runSpacing: 6,
        children: [
          rule('8–72 ký tự', password.length >= 8 && password.length <= 72),
          rule('1 chữ hoa', RegExp('[A-Z]').hasMatch(password)),
          rule('1 chữ thường', RegExp('[a-z]').hasMatch(password)),
          rule('1 chữ số', RegExp('[0-9]').hasMatch(password)),
        ],
      ),
    );
  }
}

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _email = TextEditingController();
  bool _loading = false;

  Future<void> _send() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      showMessage(context, 'Nhập email hợp lệ', error: true);
      return;
    }
    setState(() => _loading = true);
    final ok = await runAction(
      context,
      () async => ref.read(apiProvider).post('/api/auth/forgot-password', body: {'email': email}),
    );
    if (!mounted) return;
    setState(() => _loading = false);
    if (ok) context.push('/reset-password', extra: email);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Quên mật khẩu')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(CupertinoIcons.envelope_badge, size: 56, color: AppColors.primary),
          const SizedBox(height: 16),
          const Text('Xác minh bảo mật',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('Nhập email tài khoản. Hệ thống sẽ gửi mã 6 số có hiệu lực trong 10 phút.',
              textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
          const SizedBox(height: 24),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(CupertinoIcons.mail)),
          ),
          const SizedBox(height: 20),
          FilledButton(onPressed: _loading ? null : _send, child: const Text('Gửi mã')),
        ],
      ),
    );
  }
}

class ResetPasswordScreen extends ConsumerStatefulWidget {
  const ResetPasswordScreen({super.key, required this.email});

  final String email;

  @override
  ConsumerState<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends ConsumerState<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _loading = false;
  ApiException? _error;

  Future<void> _resend() async {
    await runAction(
      context,
      () async => ref.read(apiProvider).post('/api/auth/forgot-password', body: {'email': widget.email}),
      success: 'Đã gửi lại mã',
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(apiProvider).post('/api/auth/reset-password', body: {
        'email': widget.email,
        'code': _code.text.trim(),
        'newPassword': _password.text,
      });
      if (!mounted) return;
      showMessage(context, 'Đặt lại mật khẩu thành công, hãy đăng nhập lại');
      context.go('/login');
    } on ApiException catch (e) {
      setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Đặt lại mật khẩu')),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('Đã gửi mã tới ${widget.email}', style: const TextStyle(color: AppColors.textMuted)),
            const SizedBox(height: 16),
            if (_error != null) ...[
              Text(_error!.message, style: const TextStyle(color: AppColors.danger)),
              const SizedBox(height: 12),
            ],
            TextFormField(
              controller: _code,
              keyboardType: TextInputType.number,
              maxLength: 6,
              style: const TextStyle(fontSize: 22, letterSpacing: 8, fontWeight: FontWeight.w700),
              decoration: InputDecoration(labelText: 'Mã 6 số', errorText: _error?.fieldError('code')),
              validator: (v) => RegExp(r'^\d{6}$').hasMatch(v ?? '') ? null : 'Mã gồm 6 chữ số',
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: _resend, child: const Text('Gửi lại mã')),
            ),
            TextFormField(
              controller: _password,
              obscureText: true,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: 'Mật khẩu mới', errorText: _error?.fieldError('newPassword')),
              validator: validateNewPassword,
            ),
            PasswordRules(_password.text),
            const SizedBox(height: 16),
            TextFormField(
              controller: _confirm,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Nhập lại mật khẩu mới'),
              validator: (v) => v == _password.text ? null : 'Mật khẩu xác nhận không khớp',
            ),
            const SizedBox(height: 24),
            FilledButton(onPressed: _loading ? null : _submit, child: const Text('Cập nhật mật khẩu')),
          ],
        ),
      ),
    );
  }
}
