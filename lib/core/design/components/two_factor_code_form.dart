import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_theme.dart';
import '../tokens/tokens.dart';
import 'app_button.dart';
import 'app_text_field.dart';
import 'gate_header.dart';

/// The second sign-in step when the store owner has two-factor on: a 6-digit authenticator code, or a recovery code.
/// Used by the sign-in screen and by the owner gate on a registered till, so both look and behave the same.
///
/// [onVerify] runs the check and returns null on success (the caller then navigates) or the message to show under the
/// field. The form owns its text controller and its busy/error state; a complete 6-digit code is submitted on its own.
class TwoFactorCodeForm extends StatefulWidget {
  const TwoFactorCodeForm({
    super.key,
    required this.onVerify,
    required this.onCancel,
    this.cancelLabel = 'Back to sign in',
    this.subtitle =
        'Enter the 6-digit code from your authenticator app to finish signing in.',
  });

  final Future<String?> Function(String code) onVerify;
  final VoidCallback onCancel;
  final String cancelLabel;
  final String subtitle;

  @override
  State<TwoFactorCodeForm> createState() => _TwoFactorCodeFormState();
}

class _TwoFactorCodeFormState extends State<TwoFactorCodeForm> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _error = 'Enter your 6-digit code');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await widget.onVerify(code);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
    if (err != null) {
      _code.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _code.text.length,
      );
    }
  }

  void _changed(String v) {
    if (_error != null) setState(() => _error = null);
    if (RegExp(r'^\d{6}$').hasMatch(v)) _submit();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    return AutofillGroup(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GateHeader(
            icon: Icons.shield_outlined,
            title: 'Two-step verification'.tr,
            subtitle: widget.subtitle,
          ),
          const SizedBox(height: Space.s6),
          AppTextField(
            key: const Key('twoFactorCode'),
            label: 'Authentication code'.tr,
            controller: _code,
            prefixIcon: Icons.pin_outlined,
            mono: true,
            autofocus: true,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9\- ]')),
              LengthLimitingTextInputFormatter(24),
            ],
            enabled: !_busy,
            errorText: _error,
            onChanged: _changed,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: Space.s5),
          AppButton(
            key: const Key('twoFactorVerify'),
            label: 'Verify'.tr,
            size: AppButtonSize.lg,
            loading: _busy,
            onPressed: _submit,
          ),
          const SizedBox(height: Space.s3),
          AppButton(
            key: const Key('twoFactorCancel'),
            label: widget.cancelLabel,
            variant: AppButtonVariant.ghost,
            onPressed: _busy ? null : widget.onCancel,
          ),
          const SizedBox(height: Space.s4),
          Text(
            'Lost your phone? Enter one of your recovery codes instead.'.tr,
            textAlign: TextAlign.center,
            style: t.caption.copyWith(color: p.textMuted),
          ),
        ],
      ),
    );
  }
}
