import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';
import 'package:solvexo_pos/app/data/home_grid/home_grid.dart';
import 'package:solvexo_pos/app/data/home_grid/home_grid_cache.dart';
import 'package:solvexo_pos/app/modules/pos_home/controllers/pos_home_controller.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/coupon_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/custom_item_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/discount_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/gift_card_sheet.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/pos_barcode_sheet.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// The action keys a tile can point at (the server stores any string; the till knows these).
const homeGridActions = <String, (String, IconData)>{
  'hold': ('Hold sale', Icons.pause_circle_outline_rounded),
  'discount': ('Discount', Icons.percent_rounded),
  'coupon': ('Coupon', Icons.sell_rounded),
  'gift_card': ('Gift card', Icons.card_giftcard_rounded),
  'custom_item': ('Custom item', Icons.edit_note_rounded),
  'scan': ('Scan', Icons.qr_code_scanner_rounded),
};

Color? _tileColor(String? hex) {
  if (hex == null || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(hex)) return null;
  return Color(int.parse('FF${hex.substring(1)}', radix: 16));
}

/// L6 — the store's quick tiles above the catalogue. Read from the on-till cache (works offline); a manager gets a pencil to edit.
class HomeGridStrip extends StatelessWidget {
  const HomeGridStrip({super.key, required this.c, HomeGridCache? cache}) : _cache = cache;
  final PosHomeController c;
  final HomeGridCache? _cache;

  HomeGridCache get cache => _cache ?? HomeGridCache.shared;

  String _label(HomeTile t) {
    if (t.label != null && t.label!.trim().isNotEmpty) return t.label!;
    switch (t.type) {
      case HomeTileType.product:
        return c.productById(t.refId)?.name ?? '';
      case HomeTileType.category:
        return c.categoryLabel(t.refId);
      case HomeTileType.action:
        return (homeGridActions[t.refId]?.$1 ?? t.refId).tr;
    }
  }

  bool _exists(HomeTile t) => t.type == HomeTileType.product ? c.productById(t.refId) != null : c.categoryExists(t.refId);

  Future<void> run(HomeTile t) async {
    switch (t.type) {
      case HomeTileType.product:
        final p = c.productById(t.refId);
        if (p != null) c.addToCart(p);
      case HomeTileType.category:
        c.selectCategory(t.refId);
      case HomeTileType.action:
        switch (t.refId) {
          case 'hold':
            if (c.hasItems) await c.holdSale();
          case 'discount':
            if (c.hasItems) DiscountSheet.open(c);
          case 'coupon':
            if (c.hasItems) CouponSheet.open(c);
          case 'gift_card':
            GiftCardSheet.open(c);
          case 'custom_item':
            CustomItemSheet.open(c);
          case 'scan':
            Get.bottomSheet(PosBarcodeSheet(c: c), isScrollControlled: true, backgroundColor: Colors.transparent);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Obx(() {
      c.allProducts.length; // re-run when the catalogue loads
      final tiles = cache.grid.value.forRegister(c.registerId.value.isEmpty ? null : c.registerId.value, exists: _exists);
      final manager = c.isManager.value;
      if (tiles.isEmpty && !manager) return const SizedBox.shrink();
      return SizedBox(
        height: 52,
        child: ListView(
          key: const Key('homeGridStrip'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Space.s4),
          children: [
            for (final t in tiles)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: Space.s2),
                child: ActionChip(
                  key: Key('homeTile_${t.id}'),
                  avatar: t.type == HomeTileType.action ? Icon(homeGridActions[t.refId]?.$2 ?? Icons.bolt_rounded, size: 18, color: p.textPrimary) : null,
                  label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 150), child: Text(_label(t), overflow: TextOverflow.ellipsis)),
                  backgroundColor: _tileColor(t.color) ?? p.accentSoft,
                  onPressed: () => run(t),
                ),
              ),
            if (manager)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: Space.s2),
                child: ActionChip(
                  key: const Key('homeGridEdit'),
                  avatar: const Icon(Icons.edit_rounded, size: 18),
                  label: Text(tiles.isEmpty ? 'Add quick tiles'.tr : 'Edit'.tr),
                  onPressed: () => HomeGridEditSheet.open(c, cache),
                ),
              ),
          ],
        ),
      );
    });
  }
}

/// Manager edit mode: remove / reorder tiles, pin a product, a category or an action, accept best-seller suggestions, then Save (server first).
class HomeGridEditSheet extends StatefulWidget {
  const HomeGridEditSheet({super.key, required this.c, required this.cache});
  final PosHomeController c;
  final HomeGridCache cache;

  static Future<void> open(PosHomeController c, HomeGridCache cache) => AppBottomSheet.showGet<void>(HomeGridEditSheet(c: c, cache: cache), title: 'Quick tiles'.tr);

  @override
  State<HomeGridEditSheet> createState() => _HomeGridEditSheetState();
}

class _HomeGridEditSheetState extends State<HomeGridEditSheet> {
  late HomeGrid _grid = widget.cache.grid.value;
  List<HomeTile>? _suggestions;
  bool _busy = false, _loadedSuggestions = false;
  String _q = '';

  PosHomeController get c => widget.c;
  String? get _reg => c.registerId.value.isEmpty ? null : c.registerId.value;
  List<HomeTile> get _list => _reg != null && (_grid.registers[_reg] ?? const []).isNotEmpty ? _grid.registers[_reg]! : _grid.tiles;

  int _n = 0;
  void _pin(HomeTile t) => setState(() => _grid = _grid.pin(t, registerId: _reg != null && (_grid.registers[_reg] ?? const []).isNotEmpty ? _reg : null));
  String _id() => 't${DateTime.now().microsecondsSinceEpoch}_${_n++}';

  Future<void> _loadSuggestions() async {
    final s = await widget.cache.suggestions();
    if (!mounted) return;
    setState(() {
      _suggestions = s;
      _loadedSuggestions = true;
    });
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final err = await widget.cache.save(_grid);
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      CustomAppSnackbar.warning(err);
      return;
    }
    Get.back();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final list = _list;
    final scope = _reg != null && (_grid.registers[_reg] ?? const []).isNotEmpty ? null : _reg;
    final matches = _q.trim().isEmpty ? const [] : c.allProducts.where((x) => x.name.toLowerCase().contains(_q.trim().toLowerCase())).take(6).toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (list.isEmpty) Padding(padding: const EdgeInsets.only(bottom: Space.s2), child: Text('No tiles yet. Add products, categories or actions below.'.tr, style: context.type.caption.copyWith(color: p.textSecondary))),
        for (var i = 0; i < list.length; i++)
          ListTile(
            key: Key('editTile_${list[i].id}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(list[i].label ?? (list[i].type == HomeTileType.product ? (c.productById(list[i].refId)?.name ?? list[i].refId) : list[i].type == HomeTileType.category ? c.categoryLabel(list[i].refId) : (homeGridActions[list[i].refId]?.$1 ?? list[i].refId).tr)),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(icon: const Icon(Icons.arrow_upward_rounded), onPressed: i == 0 ? null : () => setState(() => _grid = _grid.move(i, i - 1, registerId: scope == null && _list != _grid.tiles ? _reg : null))),
              IconButton(icon: const Icon(Icons.arrow_downward_rounded), onPressed: i == list.length - 1 ? null : () => setState(() => _grid = _grid.move(i, i + 1, registerId: scope == null && _list != _grid.tiles ? _reg : null))),
              IconButton(key: Key('removeTile_${list[i].id}'), icon: const Icon(Icons.close_rounded), onPressed: () => setState(() => _grid = _grid.unpin(list[i].id, registerId: _list != _grid.tiles ? _reg : null))),
            ]),
          ),
        const Divider(),
        Text('Add an action'.tr, style: context.type.label),
        Wrap(spacing: Space.s2, children: [
          for (final e in homeGridActions.entries)
            ActionChip(key: Key('addAction_${e.key}'), avatar: Icon(e.value.$2, size: 16), label: Text(e.value.$1.tr), onPressed: () => _pin(HomeTile(id: _id(), type: HomeTileType.action, refId: e.key))),
        ]),
        const SizedBox(height: Space.s2),
        Text('Add a category'.tr, style: context.type.label),
        Wrap(spacing: Space.s2, children: [
          for (final id in c.categories.where((x) => x != 'All'))
            ActionChip(key: Key('addCategory_$id'), label: Text(c.categoryLabel(id)), onPressed: () => _pin(HomeTile(id: _id(), type: HomeTileType.category, refId: id))),
        ]),
        const SizedBox(height: Space.s2),
        TextField(key: const Key('tileProductSearch'), decoration: InputDecoration(labelText: 'Add a product (type its name)'.tr), onChanged: (v) => setState(() => _q = v)),
        for (final m in matches) ListTile(key: Key('addProduct_${m.productId}'), dense: true, contentPadding: EdgeInsets.zero, title: Text(m.name), trailing: const Icon(Icons.add_rounded), onTap: () => _pin(HomeTile(id: _id(), type: HomeTileType.product, refId: m.productId))),
        const SizedBox(height: Space.s2),
        if (!_loadedSuggestions)
          AppButton(key: const Key('showSuggestions'), label: 'Suggest best sellers'.tr, variant: AppButtonVariant.secondary, icon: Icons.auto_awesome_rounded, onPressed: _loadSuggestions)
        else if (_suggestions == null)
          Text('Suggestions need a connection.'.tr, style: context.type.caption.copyWith(color: p.textSecondary))
        else if (_suggestions!.isEmpty)
          Text('Nothing to suggest yet.'.tr, style: context.type.caption.copyWith(color: p.textSecondary))
        else ...[
          Text('Best sellers (last 30 days) — tap to add'.tr, style: context.type.label),
          Wrap(spacing: Space.s2, children: [
            for (final s in _suggestions!.where((s) => !list.any((t) => t.type == s.type && t.refId == s.refId)))
              ActionChip(key: Key('suggest_${s.refId}'), label: Text(s.label ?? s.refId), onPressed: () => _pin(HomeTile(id: _id(), type: s.type, refId: s.refId, label: s.label))),
          ]),
        ],
        const SizedBox(height: Space.s3),
        AppButton(key: const Key('saveHomeGrid'), label: 'Save'.tr, loading: _busy, onPressed: _save),
      ],
    );
  }
}
