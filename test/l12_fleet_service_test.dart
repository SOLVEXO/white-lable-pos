import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/fleet/fleet.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/fleet_service.dart';
import 'package:solvexo_pos/app/data/services/server_capabilities.dart';

class _Repo implements PosRepository {
  _Repo({this.force = false, this.notes = const []});
  final bool force;
  final List<WhatsNewNote> notes;
  final bodies = <Map<String, dynamic>>[];
  String? sinceAsked;
  @override
  Future<bool?> fleetHeartbeat(Map<String, dynamic> body) async {
    bodies.add(body);
    return force;
  }

  @override
  Future<List<WhatsNewNote>?> whatsNew({String? since}) async {
    sinceAsked = since;
    return notes;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ServerCapabilities.releaseTwo.value = true;
    ServerCapabilities.features..clear()..add('fleet');
  });

  FleetService make(_Repo r, {List<String>? log, String current = '1.0.4'}) => FleetService(
        repository: r,
        tracker: WhatsNewTracker(current: current),
        queueSize: () async => 4,
        employeeName: () async => 'Ali',
        syncFirst: () async => log?.add('sync'),
        signOut: () async => log?.add('signout'),
        signedIn: () => true,
      );

  test('heartbeat reports the queue and the signed-in employee', () async {
    final r = _Repo();
    await make(r).tick();
    expect(r.bodies.single['queueSize'], 4);
    expect(r.bodies.single['employeeName'], 'Ali');
    expect(r.bodies.single['appVersion'], isNotEmpty);
  });

  test('a remote sign-out syncs the queue FIRST, then signs out', () async {
    final log = <String>[];
    await make(_Repo(force: true), log: log).tick();
    expect(log, ['sync', 'signout']);
  });

  test('no heartbeat when the server does not advertise fleet or nobody is signed in', () async {
    ServerCapabilities.features.clear();
    final r = _Repo();
    await make(r).tick();
    expect(r.bodies, isEmpty);
    ServerCapabilities.features.add('fleet');
    final out = FleetService(repository: r, signedIn: () => false);
    await out.tick();
    expect(r.bodies, isEmpty);
  });

  test('What\'s new: queued after an update, nothing on a fresh install', () async {
    final note = const WhatsNewNote(version: '1.0.5', title: 'New', items: ['a']);
    final fresh = _Repo(notes: [note]);
    final f = make(fresh, current: '1.0.5');
    await f.tick(); // first run records 1.0.5 silently
    expect(f.pendingNotes.value, isNull);
    final upd = _Repo(notes: [note]);
    final u = make(upd, current: '1.0.6');
    await u.tick();
    expect(upd.sinceAsked, '1.0.5');
    expect(u.pendingNotes.value!.single.title, 'New');
  });
}
