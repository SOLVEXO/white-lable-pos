import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/printing/pdf_fallback.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// "It didn't print — here is what still works": the same document as a PDF, through the system print dialog (AirPrint / Android print
/// service), then the share sheet. Shown AFTER a failed direct print; the sale is never affected.
class PrintFallbackSheet extends StatefulWidget {
  const PrintFallbackSheet({super.key, required this.message, required this.title, required this.pdf, PdfFallbackOutput? output}) : _output = output;
  final String message;
  final String title;
  final Future<Uint8List> Function() pdf;
  final PdfFallbackOutput? _output;

  /// Opens the sheet when the app has an overlay to show it in (no-op in headless controller tests). Never throws.
  static Future<void> offer({required String message, required String title, required Future<Uint8List> Function() pdf}) async {
    if (Get.context == null) return;
    try {
      await Get.bottomSheet(
        PrintFallbackSheet(message: message, title: title, pdf: pdf),
        backgroundColor: (Get.theme.extension<AppPalette>() ?? AppPalette.light).surface,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.xl))),
        isScrollControlled: true,
      );
    } catch (_) {}
  }

  @override
  State<PrintFallbackSheet> createState() => _PrintFallbackSheetState();
}

class _PrintFallbackSheetState extends State<PrintFallbackSheet> {
  late final PdfFallbackOutput _out = widget._output ?? PdfFallbackOutput();
  bool _busy = false;
  String? _error;

  Future<void> _run(PrintFallback f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    String? err;
    try {
      err = await _out.run(f, await widget.pdf(), widget.title);
    } catch (_) {
      err = 'The PDF could not be created.';
    }
    if (!mounted) return;
    if (err == null) {
      Get.back();
    } else {
      setState(() {
        _busy = false;
        _error = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AppSheetFrame(
      title: "Couldn't print directly",
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.message, key: const Key('fallbackMessage'), style: context.type.body.copyWith(color: p.textPrimary)),
        const SizedBox(height: Space.s2),
        Text('The sale is saved. You can still get the receipt out:'.tr, style: context.type.caption.copyWith(color: p.textSecondary)),
        const SizedBox(height: Space.s3),
        AppButton(key: const Key('fallbackSystemPrint'), label: 'Print with system print (PDF)'.tr, icon: Icons.print_rounded, expand: true, onPressed: _busy ? null : () => _run(PrintFallback.systemPrint)),
        const SizedBox(height: Space.s2),
        AppButton(key: const Key('fallbackShare'), label: 'Share as PDF'.tr, icon: Icons.ios_share_rounded, variant: AppButtonVariant.secondary, expand: true, onPressed: _busy ? null : () => _run(PrintFallback.share)),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: Space.s2), child: Text(_error!, key: const Key('fallbackError'), style: context.type.caption.copyWith(color: p.dangerFg))),
      ]),
    );
  }
}
