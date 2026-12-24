/// L8 — restaurant mode (a per-store setting): tables, open tickets, split / merge bills, courses, kitchen routing and kitchen-display state.
/// Pure logic in integer minor units; the till keeps tickets locally (local-first) and the server only receives the finished sale.
library;

class RestTable {
  const RestTable({required this.id, required this.name, this.seats = 4, this.x = 0, this.y = 0});
  final String id, name;
  final int seats;
  final double x, y;
  factory RestTable.fromJson(Map<String, dynamic> j) => RestTable(id: '${j['id']}', name: '${j['name']}', seats: (j['seats'] as num?)?.toInt() ?? 4, x: (j['x'] as num?)?.toDouble() ?? 0, y: (j['y'] as num?)?.toDouble() ?? 0);
}

class RestFloor {
  const RestFloor({required this.id, required this.name, this.tables = const []});
  final String id, name;
  final List<RestTable> tables;
}

class KitchenStation {
  const KitchenStation({required this.id, required this.name, this.categoryIds = const [], this.printerId});
  final String id, name;
  final List<String> categoryIds;
  final String? printerId;
}

class RestaurantSetup {
  const RestaurantSetup({this.enabled = false, this.floors = const [], this.stations = const [], this.courses = const ['Starter', 'Main', 'Dessert']});
  final bool enabled;
  final List<RestFloor> floors;
  final List<KitchenStation> stations;
  final List<String> courses;

  static const off = RestaurantSetup();

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'floors': [for (final f in floors) {'id': f.id, 'name': f.name, 'tables': [for (final t in f.tables) {'id': t.id, 'name': t.name, 'seats': t.seats, 'x': t.x, 'y': t.y}]}],
        'stations': [for (final s in stations) {'id': s.id, 'name': s.name, 'categoryIds': s.categoryIds, 'printerId': s.printerId}],
        'courses': courses,
      };

  RestTable? table(String id) {
    for (final f in floors) {
      for (final t in f.tables) {
        if (t.id == id) return t;
      }
    }
    return null;
  }

  factory RestaurantSetup.fromJson(Map<String, dynamic> j) => RestaurantSetup(
        enabled: j['enabled'] == true,
        floors: [
          for (final f in (j['floors'] as List? ?? const []))
            if (f is Map) RestFloor(id: '${f['id']}', name: '${f['name']}', tables: [for (final t in (f['tables'] as List? ?? const [])) if (t is Map) RestTable.fromJson(t.cast<String, dynamic>())]),
        ],
        stations: [
          for (final s in (j['stations'] as List? ?? const []))
            if (s is Map) KitchenStation(id: '${s['id']}', name: '${s['name']}', categoryIds: [for (final c in (s['categoryIds'] as List? ?? const [])) '$c'], printerId: s['printerId'] as String?),
        ],
        courses: [for (final c in (j['courses'] as List? ?? const ['Starter', 'Main', 'Dessert'])) '$c'],
      );

  /// The station that prepares a category (null = no station: it is not sent to a kitchen, e.g. retail items on a restaurant till).
  KitchenStation? stationFor(String? categoryId) {
    if (categoryId == null) return null;
    for (final s in stations) {
      if (s.categoryIds.contains(categoryId)) return s;
    }
    return null;
  }
}

enum OrderKind { dineIn, takeaway, delivery }

class TicketLine {
  const TicketLine({required this.id, required this.name, required this.unitMinor, required this.qty, this.categoryId, this.course = 0, this.note, this.sentQty = 0, this.productId, this.variantId});
  final String id, name;
  final int unitMinor, qty, course, sentQty;
  final String? categoryId, note, productId, variantId;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'unitMinor': unitMinor, 'qty': qty, 'course': course, 'sentQty': sentQty, 'categoryId': categoryId, 'note': note, 'productId': productId, 'variantId': variantId};
  factory TicketLine.fromJson(Map<String, dynamic> j) => TicketLine(
        id: '${j['id']}', name: '${j['name']}', unitMinor: (j['unitMinor'] as num).toInt(), qty: (j['qty'] as num).toInt(), course: (j['course'] as num?)?.toInt() ?? 0,
        sentQty: (j['sentQty'] as num?)?.toInt() ?? 0, categoryId: j['categoryId'] as String?, note: j['note'] as String?, productId: j['productId'] as String?, variantId: j['variantId'] as String?,
      );
  int get totalMinor => unitMinor * qty;
  int get unsentQty => qty - sentQty;
  TicketLine copyWith({int? qty, int? sentQty, int? course, String? note, String? id}) => TicketLine(id: id ?? this.id, name: name, unitMinor: unitMinor, qty: qty ?? this.qty, categoryId: categoryId, course: course ?? this.course, note: note ?? this.note, sentQty: sentQty ?? this.sentQty, productId: productId, variantId: variantId);
}

/// An open bill. Dine-in tickets sit on a table; takeaway and delivery do not.
class Ticket {
  const Ticket({required this.id, required this.kind, this.tableId, this.guests = 1, this.lines = const [], this.customerNote});
  final String id;
  final OrderKind kind;
  final String? tableId, customerNote;
  final int guests;
  final List<TicketLine> lines;

  Map<String, dynamic> toJson() => {'id': id, 'kind': kind.name, 'tableId': tableId, 'guests': guests, 'customerNote': customerNote, 'lines': [for (final l in lines) l.toJson()]};
  factory Ticket.fromJson(Map<String, dynamic> j) => Ticket(
        id: '${j['id']}', kind: OrderKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => OrderKind.dineIn), tableId: j['tableId'] as String?, guests: (j['guests'] as num?)?.toInt() ?? 1,
        customerNote: j['customerNote'] as String?, lines: [for (final l in (j['lines'] as List? ?? const [])) if (l is Map) TicketLine.fromJson(l.cast<String, dynamic>())],
      );
  int get totalMinor => lines.fold(0, (s, l) => s + l.totalMinor);
  bool get isEmpty => lines.isEmpty;

  Ticket copyWith({List<TicketLine>? lines, String? tableId, int? guests, String? customerNote}) => Ticket(id: id, kind: kind, tableId: tableId ?? this.tableId, guests: guests ?? this.guests, lines: lines ?? this.lines, customerNote: customerNote ?? this.customerNote);
}

/// Split and merge. Quantities and money are conserved exactly: whatever leaves one ticket arrives on the other.
class TicketOps {
  /// Moves [qty] of line [lineId] from [from] to a new ticket [newId] on the same table. A line moved completely leaves [from]; kitchen "sent" counts travel with the units.
  static ({Ticket from, Ticket to}) splitLine(Ticket from, String lineId, int qty, {required String newId}) {
    final i = from.lines.indexWhere((l) => l.id == lineId);
    if (i < 0) throw ArgumentError('unknown line');
    final l = from.lines[i];
    if (qty < 1 || qty > l.qty) throw ArgumentError('bad quantity');
    final movedSent = (l.sentQty - (l.qty - qty)).clamp(0, qty); // the unsent units stay behind first
    final left = l.qty - qty;
    final keep = [...from.lines]..removeAt(i);
    if (left > 0) keep.insert(i, l.copyWith(qty: left, sentQty: (l.sentQty - movedSent).clamp(0, left)));
    final moved = l.copyWith(qty: qty, sentQty: movedSent, id: '${l.id}-s');
    return (from: from.copyWith(lines: keep), to: Ticket(id: newId, kind: from.kind, tableId: from.tableId, guests: 1, lines: [moved]));
  }

  /// Splits the bill evenly in [ways] parts of money (not items): returns the amounts, the remainder going to the first parts one minor unit each.
  static List<int> splitEvenly(int totalMinor, int ways) {
    if (ways < 1) throw ArgumentError('ways');
    final base = totalMinor ~/ ways, extra = totalMinor % ways;
    return [for (var i = 0; i < ways; i++) base + (i < extra ? 1 : 0)];
  }

  /// Merges [other] into [into] (same unit price + name + course + note lines combine). The result keeps [into]'s id and table.
  static Ticket merge(Ticket into, Ticket other) {
    final out = [...into.lines];
    for (final o in other.lines) {
      final k = out.indexWhere((l) => l.name == o.name && l.unitMinor == o.unitMinor && l.categoryId == o.categoryId && l.course == o.course && l.note == o.note);
      if (k >= 0) {
        out[k] = out[k].copyWith(qty: out[k].qty + o.qty, sentQty: out[k].sentQty + o.sentQty);
      } else {
        out.add(o);
      }
    }
    return into.copyWith(lines: out, guests: into.guests + other.guests);
  }

  /// Moves a dine-in ticket to another table.
  static Ticket moveTable(Ticket t, String tableId) => t.copyWith(tableId: tableId);
}

/// One job for one kitchen station: what is new since the last send, grouped by course.
class KitchenJob {
  const KitchenJob({required this.station, required this.ticketId, required this.tableId, required this.kind, required this.lines, this.isVoid = false});
  final KitchenStation? station;

  /// FIX-4: a VOID of units the kitchen already had (shown red on the kitchen screen, printed as a VOID slip)
  final bool isVoid;
  final String ticketId;
  final String? tableId;
  final OrderKind kind;
  final List<({String name, int qty, int course, String? note})> lines;

  Map<String, dynamic> toJson() => {
        'ticketId': ticketId, 'stationId': station?.id, 'stationName': station?.name, 'tableId': tableId, 'kind': kind.name, if (isVoid) 'void': true,
        'lines': [for (final l in lines) {'name': l.name, 'qty': l.qty, 'course': l.course, 'note': l.note}],
      };
}

class KitchenRouter {
  KitchenRouter(this.setup);
  final RestaurantSetup setup;

  /// Splits the not-yet-sent lines of [t] by station (a line with no station goes to a null-station job so it is never lost) and
  /// returns the jobs plus the ticket with everything marked sent. Courses later than [upToCourse] are held back (course notes: "fire starters now").
  ({List<KitchenJob> jobs, Ticket ticket}) send(Ticket t, {int upToCourse = 99}) {
    final byStation = <String?, List<({String name, int qty, int course, String? note})>>{};
    final stations = <String?, KitchenStation?>{};
    final marked = <TicketLine>[];
    for (final l in t.lines) {
      if (l.unsentQty > 0 && l.course <= upToCourse) {
        final s = setup.stationFor(l.categoryId);
        stations[s?.id] = s;
        (byStation[s?.id] ??= []).add((name: l.name, qty: l.unsentQty, course: l.course, note: l.note));
        marked.add(l.copyWith(sentQty: l.qty));
      } else {
        marked.add(l);
      }
    }
    final jobs = [
      for (final e in byStation.entries)
        KitchenJob(station: stations[e.key], ticketId: t.id, tableId: t.tableId, kind: t.kind, lines: [...e.value]..sort((a, b) => a.course.compareTo(b.course))),
    ];
    return (jobs: jobs, ticket: t.copyWith(lines: marked));
  }
}

/// Kitchen display: the order of a station's queue and the bump (done) action.
enum KitchenState { newJob, preparing, ready, served }

class KitchenQueue {
  final _jobs = <String, ({KitchenJob job, KitchenState state, DateTime at})>{};

  String _key(KitchenJob j) => '${j.ticketId}|${j.station?.id}';

  void add(KitchenJob j, DateTime at) => _jobs[_key(j)] = (job: j, state: KitchenState.newJob, at: at);

  /// Oldest first, finished jobs hidden.
  List<({KitchenJob job, KitchenState state, DateTime at})> get open => (_jobs.values.where((e) => e.state != KitchenState.served).toList()..sort((a, b) => a.at.compareTo(b.at)));

  /// newJob → preparing → ready → served
  KitchenState? bump(String ticketId, String? stationId) {
    final k = '$ticketId|$stationId';
    final e = _jobs[k];
    if (e == null) return null;
    final next = KitchenState.values[(e.state.index + 1).clamp(0, KitchenState.values.length - 1)];
    _jobs[k] = (job: e.job, state: next, at: e.at);
    return next;
  }
}
