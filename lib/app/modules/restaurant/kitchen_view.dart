import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/restaurant/kitchen_feed.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant.dart';
import 'package:solvexo_pos/app/data/restaurant/restaurant_service.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// L8 — the kitchen display: the open jobs of one station (or all), oldest first, with how long each has waited; tap to move a job
/// New → Preparing → Ready → Served. Works on the till itself or on a paired tablet (LAN, relay as the fallback).
class KitchenDisplayView extends StatefulWidget {
  const KitchenDisplayView({super.key, required this.feed, required this.setup, this.now});
  final KitchenFeed feed;
  final RestaurantSetup setup;
  final DateTime Function()? now;
  @override
  State<KitchenDisplayView> createState() => _KitchenDisplayViewState();
}

class _KitchenDisplayViewState extends State<KitchenDisplayView> {
  List<KitchenEntry> _all = const [];
  StreamSubscription<List<KitchenEntry>>? _sub;
  Timer? _tick;
  String? _station;

  @override
  void initState() {
    super.initState();
    _all = widget.feed.current;
    _sub = widget.feed.entries.listen((e) => setState(() => _all = e));
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => setState(() {})); // the waiting times
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tick?.cancel();
    widget.feed.dispose();
    super.dispose();
  }

  static String _stateLabel(KitchenState s) => switch (s) { KitchenState.newJob => 'New', KitchenState.preparing => 'Preparing', KitchenState.ready => 'Ready', KitchenState.served => 'Served' };
  static String _nextLabel(KitchenState s) => switch (s) { KitchenState.newJob => 'Start', KitchenState.preparing => 'Ready', KitchenState.ready => 'Served', KitchenState.served => '' };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = context.type;
    final now = (widget.now ?? DateTime.now)();
    final shown = [for (final e in _all) if (e.state != KitchenState.served && (_station == null || e.job.station?.id == _station)) e]..sort((a, b) => a.at.compareTo(b.at));
    return AppPage(
      title: 'Kitchen'.tr,
      maxWidth: 1400,
      body: ListView(padding: const EdgeInsets.all(Space.s4), children: [
        if (widget.setup.stations.length > 1)
          Wrap(spacing: Space.s2, children: [
            ChoiceChip(key: const Key('stationAll'), label: Text('All'.tr), selected: _station == null, onSelected: (_) => setState(() => _station = null)),
            for (final s in widget.setup.stations) ChoiceChip(key: Key('station_${s.id}'), label: Text(s.name), selected: _station == s.id, onSelected: (_) => setState(() => _station = s.id)),
          ]),
        if (shown.isEmpty) Padding(padding: const EdgeInsets.all(Space.s6), child: Center(child: Text('No open orders.'.tr, key: const Key('kitchenEmpty'), style: t.title.copyWith(color: p.textSecondary)))),
        Wrap(spacing: Space.s3, runSpacing: Space.s3, children: [
          for (final e in shown)
            SizedBox(
              width: 280,
              child: AppCard(
                key: Key('job_${e.key}'),
                color: e.job.isVoid ? p.dangerSoft : (now.difference(e.at).inMinutes >= 15 && e.state != KitchenState.ready ? p.warningSoft : null),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Expanded(child: Text(e.job.kind == OrderKind.dineIn ? '${'Table'.tr} ${e.tableName}' : (e.job.kind == OrderKind.takeaway ? 'Takeaway'.tr : 'Delivery'.tr), style: t.title)),
                    Text('${now.difference(e.at).inMinutes} ${'min'.tr}', key: Key('age_${e.key}'), style: t.label),
                  ]),
                  if (e.job.isVoid) Text('VOID — do not make'.tr, key: Key('voidBanner_${e.key}'), style: t.title.copyWith(color: p.danger)),
                  if (e.job.station != null) Text(e.job.station!.name, style: t.caption.copyWith(color: p.textSecondary)),
                  const Divider(),
                  for (final l in e.job.lines) ...[
                    Text('${l.qty} × ${l.name}', style: e.job.isVoid ? t.body.copyWith(decoration: TextDecoration.lineThrough, color: p.danger) : t.body),
                    if (l.note != null && l.note!.isNotEmpty) Text('» ${l.note}', style: t.caption.copyWith(color: p.warningFg)),
                  ],
                  const SizedBox(height: Space.s2),
                  Text(_stateLabel(e.state).tr, style: t.caption.copyWith(color: p.textSecondary)),
                  AppButton(key: Key('bump_${e.key}'), label: _nextLabel(e.state).tr, onPressed: () => widget.feed.bump(e.key)),
                ]),
              ),
            ),
        ]),
      ]),
    );
  }
}
