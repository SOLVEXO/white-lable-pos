import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../tokens/tokens.dart';

/// "Sign in with Apple" button following Apple's HIG for custom buttons: black fill with white label in light mode, white
/// fill with black label in dark mode, the Apple mark, 48 high. Only ever built behind `AppEnv.appleSignInEnabled`.
class AppleSignInButton extends StatelessWidget {
  const AppleSignInButton({super.key, required this.onPressed, this.loading = false, this.label = 'Sign in with Apple'});
  final VoidCallback? onPressed;
  final bool loading;
  final String label;

  @override
  Widget build(BuildContext context) {
    final dark = context.palette.isDark;
    final fill = dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
    final fg = dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    final enabled = onPressed != null && !loading;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Opacity(
        opacity: onPressed == null && !loading ? 0.38 : 1,
        child: Material(
          color: fill,
          shape: const RoundedRectangleBorder(borderRadius: Radii.rMd),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: loading ? CircularProgressIndicator(strokeWidth: 2.2, color: fg) : Icon(Icons.apple, size: 22, color: fg),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, height: 20 / 15, color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
