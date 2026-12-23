import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/fleet/fleet.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/idle_lock_service.dart';
import 'package:solvexo_pos/app/data/services/pending_sale_sync_service.dart';
import 'package:solvexo_pos/app/data/services/reachability_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';
import 'package:solvexo_pos/app/components/custom_app_snack_bar.dart';

/// L12 — the till's fleet duties: a periodic heartbeat (real app version, queue size, who is signed in), acting on the owner's remote sign-out, and the
/// "What's new" sheet once after an update. Everything here is best-effort: a missed heartbeat or a failed notes call never reaches the cashier.
class FleetService extends GetxService {
  FleetService({PosRepository? repository, WhatsNewTracker? tracker, Duration every = const Duration(minutes: 5), Future<int> Function()? queueSize, Future<String?> Function()? employeeName, Future<void> Function()? syncFirst, Future<void> Function()? signOut, bool Function()? signedIn})
      : _repo = repository ?? PosRepository(),
        _tracker = tracker ?? WhatsNewTracker(),
        _every = every,
        _queueSize = queueSize ?? (() async => Get.isRegistered<PendingSaleSyncService>() ? Get.find<PendingSaleSyncService>().unresolvedCount.value : 0),
        _employee = employeeName ?? AppPreferences.getPosEmployeeName,
        _syncFirst = syncFirst ?? _defaultSync,
        _signOut = signOut ?? _defaultSignOut,
        _signedIn = signedIn ?? (() => (AppPreferences.cachedToken ?? '').isNotEmpty);

  final PosRepository _repo;
  final WhatsNewTracker _tracker;
  final Duration _every;
  final Future<int> Function() _queueSize;
  final Future<String?> Function() _employee;
  final Future<void> Function() _syncFirst;
  final Future<void> Function() _signOut;
  final bool Function() _signedIn;
  Timer? _timer;
  Worker? _link, _notes;
  bool _busy = false, _notesChecked = false;

  /// Notes waiting to be shown (set by the first good tick after an update).
  final Rxn<List<WhatsNewNote>> pendingNotes = Rxn<List<WhatsNewNote>>();

  static Future<void> _defaultSync() async {
    if (Get.isRegistered<PendingSaleSyncService>()) await Get.find<PendingSaleSyncService>().syncNow(ignoreBackoff: true);
  }

  /// A remote sign-out never discards anything: queued sales are synced first (best effort), then the till locks and ends the owner's elevated session.
  static Future<void> _defaultSignOut() async {
    if (Get.isRegistered<IdleLockService>()) await Get.find<IdleLockService>().lock();
    CustomAppSnackbar.warning('The store owner signed this till out. Enter your PIN to continue.'.tr);
  }

  void start() {
    _notes?.dispose();
    _notes = ever<List<WhatsNewNote>?>(pendingNotes, (n) {
      if (n == null || n.isEmpty) return;
      Future<void>.delayed(const Duration(seconds: 2), () {
        final c = Get.context;
        final locked = Get.isRegistered<IdleLockService>() && Get.find<IdleLockService>().locked.value;
        if (c != null && c.mounted && !locked) {
          unawaited(showIfPending(c));
        } else {
          pendingNotes.value = n; // try again later (locked / still on a sign-in screen)
        }
      });
    });
    _timer?.cancel();
    _timer = Timer.periodic(_every, (_) => unawaited(tick()));
    if (Get.isRegistered<ReachabilityService>()) {
      _link?.dispose();
      _link = ever<ServerLink>(Get.find<ReachabilityService>().link, (l) {
        if (l == ServerLink.up) unawaited(tick());
      });
    }
    unawaited(tick());
  }

  @override
  void onClose() {
    _timer?.cancel();
    _link?.dispose();
    _notes?.dispose();
    super.onClose();
  }

  Future<void> tick() async {
    if (_busy || !_signedIn() || !ServerCapabilities.advertises('fleet')) return;
    _busy = true;
    try {
      final body = heartbeatBody(queueSize: await _queueSize(), employeeName: await _employee(), osVersion: _os());
      final force = await _repo.fleetHeartbeat(body);
      if (force == true) {
        try {
          await _syncFirst().timeout(const Duration(seconds: 20));
        } catch (_) {/* offline or slow: nothing is lost, the queue stays */}
        await _signOut();
      }
      if (force != null && !_notesChecked) {
        _notesChecked = true;
        await _loadNotes();
      }
    } catch (e) {
      debugPrint('fleet tick: $e');
    } finally {
      _busy = false;
    }
  }

  static String? _os() {
    try {
      return '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'.trim();
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadNotes() async {
    final since = await _tracker.sinceToShow();
    if (since == null) return;
    final notes = _tracker.relevant(await _repo.whatsNew(since: since) ?? const []);
    if (notes.isEmpty) {
      await _tracker.markShown(); // nothing to say about this update
      return;
    }
    pendingNotes.value = notes;
  }

  /// Shows the sheet if notes are waiting (called by the shell when it is on screen). Marks them shown once the sheet is closed.
  Future<void> showIfPending(BuildContext context) async {
    final notes = pendingNotes.value;
    if (notes == null || notes.isEmpty) return;
    pendingNotes.value = null;
    await AppBottomSheet.show<void>(context, title: "What's new", builder: (ctx) => WhatsNewSheet(notes: notes));
    await _tracker.markShown();
  }
}

class WhatsNewSheet extends StatelessWidget {
  const WhatsNewSheet({super.key, required this.notes});
  final List<WhatsNewNote> notes;

  @override
  Widget build(BuildContext context) {
    final t = context.type, p = context.palette;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final n in notes) ...[
        Text('${n.title}  ·  ${n.version}', key: Key('whatsNew_${n.version}'), style: t.subtitle.copyWith(color: p.textPrimary)),
        const SizedBox(height: Space.s2),
        for (final i in n.items) Padding(padding: const EdgeInsets.only(bottom: Space.s1), child: Text('•  $i', style: t.body.copyWith(color: p.textSecondary))),
        const SizedBox(height: Space.s4),
      ],
      AppButton(key: const Key('whatsNewDone'), label: 'Got it'.tr, onPressed: () => Navigator.of(context).pop()),
    ]);
  }
}
