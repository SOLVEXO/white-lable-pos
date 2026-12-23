import 'package:get/get.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/utils/receipt_logo.dart';

/// The label as the printer will draw it: the very 1-bit dots of the print job (not a lookalike widget), on white with a thin edge so the
/// label's border is visible on the dark theme too.
class LabelPreview extends StatefulWidget {
  const LabelPreview({super.key, required this.bitmap, this.maxHeight = 170});
  final LogoBitmap? bitmap;
  final double maxHeight;
  @override
  State<LabelPreview> createState() => _LabelPreviewState();
}

class _LabelPreviewState extends State<LabelPreview> {
  ui.Image? _image;
  LogoBitmap? _for;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  @override
  void didUpdateWidget(LabelPreview old) {
    super.didUpdateWidget(old);
    if (!identical(old.bitmap, widget.bitmap)) _decode();
  }

  void _decode() {
    final b = widget.bitmap;
    _for = b;
    if (b == null) {
      setState(() => _image = null);
      return;
    }
    ui.decodeImageFromPixels(b.toRgba(), b.width, b.height, ui.PixelFormat.rgba8888, (img) {
      if (!mounted || !identical(_for, b)) {
        img.dispose();
        return;
      }
      setState(() {
        _image?.dispose();
        _image = img;
      });
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final b = widget.bitmap;
    return Container(
      key: const Key('labelPreview'),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(Space.s2),
      decoration: BoxDecoration(color: p.fill, borderRadius: Radii.rMd),
      child: _image == null || b == null
          ? SizedBox(height: widget.maxHeight / 2, child: Center(child: Text('No preview'.tr, style: context.type.caption.copyWith(color: p.textMuted))))
          : ConstrainedBox(
              constraints: BoxConstraints(maxHeight: widget.maxHeight),
              child: AspectRatio(
                aspectRatio: b.width / b.height,
                child: DecoratedBox(
                  decoration: BoxDecoration(border: Border.all(color: p.border), color: p.qrLight), // paper stays white (the QR-light token) in every theme
                  child: RawImage(image: _image, fit: BoxFit.fill, filterQuality: FilterQuality.none),
                ),
              ),
            ),
    );
  }
}
