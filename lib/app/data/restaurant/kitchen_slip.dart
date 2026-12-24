import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';

/// What the kitchen reads: station, table / order type, time, then the items by course with their notes. Plain strings first so the layout is
/// testable without a printer; [kitchenSlipBytes] turns the same lines into ESC/POS.
List<String> kitchenSlipLines(KitchenJob j, {required String tableName, required String time, List<String> courseNames = const ['Starter', 'Main', 'Dessert'], bool reprint = false}) {
  String course(int c) => c >= 0 && c < courseNames.length ? courseNames[c] : 'Course ${c + 1}';
  final where = j.kind == OrderKind.dineIn ? 'TABLE $tableName' : j.kind == OrderKind.takeaway ? 'TAKEAWAY' : 'DELIVERY';
  final out = <String>[if (reprint) '*** REPRINT ***', (j.station?.name ?? 'KITCHEN').toUpperCase(), where, time, '--------------------------------'];
  int? last;
  for (final l in j.lines) {
    if (l.course != last) {
      if (courseNames.length > 1 || l.course != 0) out.add('-- ${course(l.course)} --');
      last = l.course;
    }
    out.add('${l.qty} x ${l.name}');
    if (l.note != null && l.note!.trim().isNotEmpty) out.add('   >> ${l.note!.trim()}');
  }
  return out;
}

Future<List<int>> kitchenSlipBytes(List<String> lines, {PaperSize paper = PaperSize.mm80, CapabilityProfile? profile}) async {
  final g = Generator(paper, profile ?? await CapabilityProfile.load());
  var b = <int>[...g.reset()];
  for (var i = 0; i < lines.length; i++) {
    final big = i == 1 || i == 2; // station and table
    b += g.text(lines[i], styles: PosStyles(bold: big, height: big ? PosTextSize.size2 : PosTextSize.size1, width: big ? PosTextSize.size2 : PosTextSize.size1));
  }
  b += g.feed(2);
  b += g.cut();
  return b;
}
