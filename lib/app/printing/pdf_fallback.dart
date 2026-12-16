import 'dart:typed_data';

import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:solvexo_pos/app/printing/print_dispatcher.dart';

/// The universal fallback: the same document as a PDF, through the OS print dialog (AirPrint / Android print service) or the share sheet.
/// Injectable so tests never open a dialog.
class PdfFallbackOutput {
  PdfFallbackOutput({
    Future<bool> Function(Uint8List pdf, String name)? systemPrint,
    Future<void> Function(Uint8List pdf, String name)? share,
  })  : _print = systemPrint ?? ((pdf, name) => Printing.layoutPdf(name: name, onLayout: (_) async => pdf)),
        _share = share ?? ((pdf, name) async {
              await SharePlus.instance.share(ShareParams(files: [XFile.fromData(pdf, mimeType: 'application/pdf', name: '$name.pdf')], fileNameOverrides: ['$name.pdf']));
            });

  final Future<bool> Function(Uint8List pdf, String name) _print;
  final Future<void> Function(Uint8List pdf, String name) _share;

  /// Runs [f]. Returns an error text or null. Never throws.
  Future<String?> run(PrintFallback f, Uint8List pdf, String name) async {
    try {
      switch (f) {
        case PrintFallback.systemPrint:
          await _print(pdf, name);
        case PrintFallback.share:
          await _share(pdf, name);
      }
      return null;
    } catch (_) {
      return f == PrintFallback.systemPrint ? 'The system print dialog could not be opened.' : 'The share sheet could not be opened.';
    }
  }
}
