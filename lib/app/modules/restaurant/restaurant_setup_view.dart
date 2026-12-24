import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/components/owner_unlock_button.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/app/modules/pos/utils/pos_access.dart';
import 'package:solvexo_pos/app/modules/pos/views/pos_hub_widgets.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/app/printing/models/printer_profile.dart';
import 'package:solvexo_pos/app/printing/printer_profile_store.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

class _T {
  _T(this.id, String name, this.seats) : name = TextEditingController(text: name);
  String id;
  final TextEditingController name;
  int seats;
}

class _F {
  _F(this.id, String name, this.tables) : name = TextEditingController(text: name);
  String id;
  final TextEditingController name;
  final List<_T> tables;
}

class _S {
  _S(this.id, String name, this.categoryIds, this.printerId) : name = TextEditingController(text: name);
  String id;
  final TextEditingController name;
  final Set<String> categoryIds;
  String? printerId;
}

/// Settings → Restaurant mode (owner only, behind the owner gate): the on / off switch, floors and tables, kitchen stations with their
/// printer and categories, and the course names. Saves to the same store setting the web panel edits (`PUT /api/pos/store/restaurant`).
class RestaurantSetupView extends StatefulWidget {
  const RestaurantSetupView({super.key, this.repository, this.service, this.isOwner, this.categories, this.printers});
  final PosRepository? repository;
  final RestaurantService? service;
  final Future<bool> Function()? isOwner;

  /// id → name of the store's categories (null = read them from the Sell screen's controller).
  final Map<String, String> Function()? categories;
  final Future<List<PrinterProfile>> Function()? printers;

  @override
  State<RestaurantSetupView> createState() => _RestaurantSetupViewState();
}

class _RestaurantSetupViewState extends State<RestaurantSetupView> {
  late final PosRepository _repo = widget.repository ?? PosRepository();
  RestaurantService get svc => widget.service ?? RestaurantService.shared;
  bool _owner = false, _on = false, _busy = false;
  final _floors = <_F>[];
  final _stations = <_S>[];
  final _courses = TextEditingController();
  List<PrinterProfile> _printers = const [];
  Map<String, String> _cats = const {};
  int _n = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _courses.dispose();
    super.dispose();
  }

  String _id(String p) => '$p${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_n++}';

  Future<void> _load() async {
    _owner = await (widget.isOwner ?? () async => (await PosAccess.current()).isOwner)();
    await svc.refreshSetup();
    final s = svc.setup.value;
    _on = s.enabled;
    _floors
      ..clear()
      ..addAll([for (final f in s.floors) _F(f.id, f.name, [for (final t in f.tables) _T(t.id, t.name, t.seats)])]);
    _stations
      ..clear()
      ..addAll([for (final k in s.stations) _S(k.id, k.name, {...k.categoryIds}, k.printerId)]);
    _courses.text = s.courses.join(', ');
    _printers = [for (final p in await (widget.printers ?? () => PrinterProfileStore().load())()) if (p.role == PrinterRole.kitchen || p.role == PrinterRole.receipt) p];
    _cats = widget.categories != null ? widget.categories!() : _controllerCats();
    if (mounted) setState(() {});
  }

  Map<String, String> _controllerCats() {
    if (!Get.isRegistered<PosHomeController>()) return const {};
    final c = Get.find<PosHomeController>();
    return {for (final id in c.categories) if (id != 'All') id: c.categoryLabel(id)};
  }

  Map<String, dynamic> _body() => {
        'enabled': _on,
        'floors': [
          for (final f in _floors) {'id': f.id, 'name': f.name.text.trim(), 'tables': [for (final t in f.tables) {'id': t.id, 'name': t.name.text.trim(), 'seats': t.seats}]},
        ],
        'stations': [
          for (final k in _stations) {'id': k.id, 'name': k.name.text.trim(), 'categoryIds': k.categoryIds.toList(), 'printerId': k.printerId},
        ],
        'courses': [for (final c in _courses.text.split(',')) if (c.trim().isNotEmpty) c.trim()],
      };

  /// Local checks so the owner gets the message in their language before the server's.
  String? validate() {
    if (_floors.any((f) => f.name.text.trim().isEmpty) || _floors.any((f) => f.tables.any((t) => t.name.text.trim().isEmpty))) return 'Every floor and table needs a name.'.tr;
    if (_stations.any((k) => k.name.text.trim().isEmpty)) return 'Every kitchen station needs a name.'.tr;
    if (_on && _floors.every((f) => f.tables.isEmpty)) return 'Add at least one table, or switch restaurant mode off.'.tr;
    return null;
  }

  Future<void> _save() async {
    final err = validate();
    if (err != null) {
      CustomAppSnackbar.warning(err);
      return;
    }
    setState(() => _busy = true);
    final sid = (await AppPreferences.getStoreId()) ?? '';
    final r = await _repo.putRestaurantSetup(sid, _body());
    if (r.success) await svc.refreshSetup();
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.success) {
      CustomAppSnackbar.success('Saved.'.tr);
    } else {
      CustomAppSnackbar.warning(r.message ?? 'Could not save — check the connection and try again.'.tr);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final edit = _owner;
    return HubScaffold(
      title: 'Restaurant mode'.tr,
      listKey: const Key('restaurantSetupList'),
      children: [
        if (!edit)
          Padding(
            padding: const EdgeInsets.all(Space.s3),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Only the owner can change restaurant mode.'.tr, key: const Key('restaurantReadOnly'), style: t.body.copyWith(color: p.textSecondary)),
              OwnerUnlockButton(onUnlocked: _load),
            ]),
          ),
        HubSection('Mode'.tr, [
          SwitchListTile.adaptive(key: const Key('restaurantEnable'), title: Text('Restaurant mode'.tr), subtitle: Text('Tables, open bills and a kitchen screen'.tr), value: _on, onChanged: edit ? (v) => setState(() => _on = v) : null),
        ]),
        HubSection('Floors and tables'.tr, [
          for (var i = 0; i < _floors.length; i++)
            Padding(
              padding: const EdgeInsets.all(Space.s3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: TextField(key: Key('floorName$i'), controller: _floors[i].name, enabled: edit, decoration: InputDecoration(labelText: 'Floor name'.tr))),
                  IconButton(key: Key('removeFloor$i'), icon: const Icon(Icons.delete_outline), onPressed: edit ? () => setState(() => _floors.removeAt(i)) : null),
                ]),
                for (var k = 0; k < _floors[i].tables.length; k++)
                  Row(children: [
                    Expanded(child: TextField(key: Key('tableName${i}_$k'), controller: _floors[i].tables[k].name, enabled: edit, decoration: InputDecoration(labelText: 'Table'.tr))),
                    IconButton(icon: const Icon(Icons.remove_circle_outline), onPressed: edit && _floors[i].tables[k].seats > 1 ? () => setState(() => _floors[i].tables[k].seats--) : null),
                    Text('${_floors[i].tables[k].seats}', key: Key('seats${i}_$k')),
                    IconButton(key: Key('seatsPlus${i}_$k'), icon: const Icon(Icons.add_circle_outline), onPressed: edit ? () => setState(() => _floors[i].tables[k].seats++) : null),
                    IconButton(key: Key('removeTable${i}_$k'), icon: const Icon(Icons.close), onPressed: edit ? () => setState(() => _floors[i].tables.removeAt(k)) : null),
                  ]),
                Align(alignment: Alignment.centerLeft, child: TextButton.icon(key: Key('addTable$i'), icon: const Icon(Icons.add), label: Text('Add a table'.tr), onPressed: edit ? () => setState(() => _floors[i].tables.add(_T(_id('t'), 'T${_floors[i].tables.length + 1}', 4))) : null)),
              ]),
            ),
          Padding(padding: const EdgeInsets.all(Space.s3), child: AppButton(key: const Key('addFloor'), label: 'Add a floor'.tr, icon: Icons.add, variant: AppButtonVariant.secondary, onPressed: edit ? () => setState(() => _floors.add(_F(_id('f'), 'Floor ${_floors.length + 1}', []))) : null)),
        ]),
        HubSection('Kitchen stations'.tr, [
          for (var i = 0; i < _stations.length; i++)
            Padding(
              padding: const EdgeInsets.all(Space.s3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: TextField(key: Key('stationName$i'), controller: _stations[i].name, enabled: edit, decoration: InputDecoration(labelText: 'Station name'.tr))),
                  IconButton(key: Key('removeStation$i'), icon: const Icon(Icons.delete_outline), onPressed: edit ? () => setState(() => _stations.removeAt(i)) : null),
                ]),
                DropdownButtonFormField<String?>(
                  key: Key('stationPrinter$i'),
                  initialValue: _printers.any((x) => x.id == _stations[i].printerId) ? _stations[i].printerId : null,
                  decoration: InputDecoration(labelText: 'Printer'.tr),
                  items: [DropdownMenuItem<String?>(value: null, child: Text('Kitchen screen only'.tr)), for (final pr in _printers) DropdownMenuItem<String?>(value: pr.id, child: Text(pr.name))],
                  onChanged: edit ? (v) => setState(() => _stations[i].printerId = v) : null,
                ),
                if (_cats.isNotEmpty)
                  Wrap(spacing: Space.s2, children: [
                    for (final c in _cats.entries)
                      FilterChip(
                        key: Key('stationCat${i}_${c.key}'),
                        label: Text(c.value),
                        selected: _stations[i].categoryIds.contains(c.key),
                        onSelected: edit
                            ? (on) => setState(() {
                                  if (on) {
                                    for (final o in _stations) {
                                      o.categoryIds.remove(c.key); // a category belongs to one station
                                    }
                                    _stations[i].categoryIds.add(c.key);
                                  } else {
                                    _stations[i].categoryIds.remove(c.key);
                                  }
                                })
                            : null,
                      ),
                  ]),
              ]),
            ),
          Padding(padding: const EdgeInsets.all(Space.s3), child: AppButton(key: const Key('addStation'), label: 'Add a station'.tr, icon: Icons.add, variant: AppButtonVariant.secondary, onPressed: edit ? () => setState(() => _stations.add(_S(_id('k'), 'Kitchen', {}, null))) : null)),
        ]),
        HubSection('Courses'.tr, [
          Padding(padding: const EdgeInsets.all(Space.s3), child: TextField(key: const Key('courses'), controller: _courses, enabled: edit, decoration: InputDecoration(labelText: 'Course names, separated by commas'.tr))),
        ]),
        Padding(padding: const EdgeInsets.all(Space.s3), child: AppButton(key: const Key('saveRestaurant'), label: 'Save'.tr, loading: _busy, onPressed: edit ? _save : null)),
      ],
    );
  }
}
