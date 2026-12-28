import 'package:solvexo_pos/core/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

/// Full-screen camera barcode scanner. Pops with the decoded barcode string
/// once a code is detected, or null if the user backs out.
///
/// G5.1 CONTINUOUS mode ([onCode] given): the camera stays open and every new code goes to [onCode], which answers a short line to show
/// ("Added Rice 5kg", "Not found: 123…"). The same code is ignored for 1.5 s (no double add while it is still in view); Done closes it.
/// The scan box — ONE rectangle used for both the drawn frame and mobile_scanner's `scanWindow`, so what you see is exactly what is read.
/// Landscape-shaped (EAN-13 / Code128 are wide), centred in the camera area [area], on any screen size or orientation.
Rect posScanBoxRect(Size area) {
  final maxW = (area.width - 2 * 24).clamp(120.0, 420.0);
  var w = maxW;
  var h = w * 0.5; // 2:1
  final maxH =
      area.height * 0.6; // landscape phones: never taller than 60% of the view
  if (h > maxH) {
    h = maxH;
    w = (h * 2).clamp(120.0, maxW);
  }
  return Rect.fromCenter(
    center: Offset(area.width / 2, area.height / 2),
    width: w,
    height: h,
  );
}

class PosScanCameraView extends StatefulWidget {
  const PosScanCameraView({super.key, this.onCode, this.title});
  final Future<String?> Function(String code)? onCode;
  final String? title;

  @override
  State<PosScanCameraView> createState() => _PosScanCameraViewState();
}

class _PosScanCameraViewState extends State<PosScanCameraView> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _handled = false;
  String? _lastCode;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _lastLine;
  int _count = 0;
  bool _working = false;
  bool _flash = false;

  /// Short beep + haptic and a brief highlight of the box: the scan was accepted.
  void _feedback() {
    HapticFeedback.mediumImpact();
    SystemSound.play(SystemSoundType.click);
    if (!mounted) return;
    setState(() => _flash = true);
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _flash = false);
    });
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    if (capture.barcodes.isEmpty) return;
    final code = capture.barcodes.first.rawValue;
    if (code == null || code.isEmpty) return;
    final onCode = widget.onCode;
    if (onCode == null) {
      _handled = true;
      _feedback();
      Get.back(result: code);
      return;
    }
    final now = DateTime.now();
    if (_working ||
        (code == _lastCode &&
            now.difference(_lastAt) < const Duration(milliseconds: 1500))) {
      return;
    }
    _lastCode = code;
    _lastAt = now;
    _working = true;
    _feedback();
    onCode(code).then((line) {
      if (!mounted) return;
      setState(() {
        _count++;
        _lastLine = line ?? code;
        _working = false;
      });
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Always dark: a camera viewfinder reads best on ink, whatever the app theme.
    return InkScope(
      lightStatusBar: true,
      child: Builder(
        builder: (context) {
          final p = context.palette;
          return Scaffold(
            backgroundColor: p.media,
            appBar: AppBar(
              backgroundColor: p.media,
              foregroundColor: p.onMedia,
              title: Text(
                widget.title ??
                    (widget.onCode != null
                        ? 'Keep scanning'.tr
                        : 'Scan barcode'.tr),
                style: context.type.title.copyWith(color: p.onMedia),
              ),
              actions: [
                IconButton(
                  tooltip: 'Torch'.tr,
                  constraints: const BoxConstraints(
                    minWidth: Space.minTouch,
                    minHeight: Space.minTouch,
                  ),
                  icon: ValueListenableBuilder(
                    valueListenable: _controller,
                    builder: (context, state, child) => Icon(
                      state.torchState == TorchState.on
                          ? Icons.flash_on_rounded
                          : Icons.flash_off_rounded,
                      color: p.onMedia,
                    ),
                  ),
                  onPressed: () => _controller.toggleTorch(),
                ),
              ],
            ),
            body: LayoutBuilder(
              builder: (context, box) {
                final window = posScanBoxRect(
                  Size(box.maxWidth, box.maxHeight),
                );
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: MobileScanner(
                        controller: _controller,
                        onDetect: _onDetect,
                        scanWindow: window,
                        errorBuilder: (context, error) =>
                            ScanCameraProblem(error: error),
                      ),
                    ),
                    Positioned.fromRect(
                      rect: window,
                      child: AnimatedContainer(
                        key: const Key('scanBox'),
                        duration: const Duration(milliseconds: 120),
                        decoration: BoxDecoration(
                          color: _flash
                              ? p.accent.withValues(alpha: 0.28)
                              : Colors.transparent,
                          border: Border.all(
                            color: p.accent,
                            width: _flash ? 5 : 3,
                          ),
                          borderRadius: Radii.rLg,
                        ),
                      ),
                    ),
                    Positioned(
                      top: window.bottom + Space.s3,
                      left: Space.s4,
                      right: Space.s4,
                      child: Text(
                        'Place the barcode inside the box'.tr,
                        key: const Key('scanHint'),
                        textAlign: TextAlign.center,
                        style: context.type.body.copyWith(color: p.onMedia),
                      ),
                    ),
                    Positioned(
                      bottom: Space.s10,
                      left: Space.s4,
                      right: Space.s4,
                      child: widget.onCode == null
                          ? const SizedBox.shrink()
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _lastLine ?? 'Scan one item after another'.tr,
                                  key: const Key('scanLastLine'),
                                  textAlign: TextAlign.center,
                                  style: context.type.body.copyWith(
                                    color: p.onMedia,
                                  ),
                                ),
                                if (_count > 0)
                                  Text(
                                    '@a0 scanned'.trParams({'a0': '$_count'}),
                                    key: const Key('scanCount'),
                                    style: context.type.caption.copyWith(
                                      color: p.onMediaMuted,
                                    ),
                                  ),
                                const SizedBox(height: Space.s3),
                                AppButton(
                                  key: const Key('scanDone'),
                                  label: 'Done'.tr,
                                  onPressed: () => Get.back<String>(),
                                ),
                              ],
                            ),
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// The camera could not start (permission denied / turned off in Settings / no camera): say so plainly and offer the way out — the barcode can
/// always be typed or searched by name, so nothing is blocked.
class ScanCameraProblem extends StatelessWidget {
  const ScanCameraProblem({
    super.key,
    required this.error,
    this.onOpenSettings,
  });
  final MobileScannerException error;
  final Future<void> Function()? onOpenSettings;

  bool get denied => error.errorCode == MobileScannerErrorCode.permissionDenied;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Space.s6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.no_photography_outlined,
              color: p.onMediaMuted,
              size: IconSizes.xl,
            ),
            const SizedBox(height: Space.s3),
            Text(
              denied ? 'Camera access is off' : 'The camera could not start',
              key: const Key('scanProblemTitle'),
              style: context.type.title.copyWith(color: p.onMedia),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Space.s2),
            Text(
              denied
                  ? 'Allow the camera in Settings to scan barcodes. Until then, type the barcode or search by name — selling is not affected.'
                  : 'You can type the barcode or search by name instead.',
              key: const Key('scanProblemBody'),
              style: context.type.body.copyWith(color: p.onMediaMuted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Space.s4),
            if (denied)
              AppButton(
                key: const Key('scanOpenSettings'),
                label: 'Open Settings'.tr,
                onPressed: () =>
                    (onOpenSettings ??
                    () async {
                      await openAppSettings();
                    })(),
              ),
            const SizedBox(height: Space.s2),
            AppButton(
              key: const Key('scanTypeInstead'),
              label: 'Type it instead'.tr,
              variant: AppButtonVariant.secondary,
              onPressed: () => Get.back<String>(),
            ),
          ],
        ),
      ),
    );
  }
}
