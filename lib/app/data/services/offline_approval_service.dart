import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as hashing;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:solvexo_pos/app/data/local/queue_cipher.dart';

/// L2.3 — manager-PIN approval WITHOUT internet.
///
/// What is kept on the till, per manager who has PIN-signed-in on this device while online: a slow salted PBKDF2-HMAC-SHA256 verifier
/// (per-manager random salt, [iterations] rounds — never the PIN or the server's hash). Everything (verifiers, the per-device key the server
/// issued, the attempt counters, the report outbox) is ONE blob sealed with AES-256-GCM under the key held in the Keychain / Keystore
/// ([AesGcmQueueCipher], flutter_secure_storage), so a copied backup or database shows nothing.
///
/// A correct PIN offline yields an `offapp.<payload>.<mac>` approval, MAC'd with the per-device key. It goes wherever a manager's token goes;
/// the server accepts it only for a manager who existed, was active and still had that PIN when the row syncs — otherwise the row is parked.
/// Wrong PINs are counted PER MANAGER on the device (shared by every screen, kept across restarts): 5 wrong → locked 5 min, then 15, 60, 240.
///
/// FIX-10: the same sealed verifiers (now kept for EVERY employee who PIN-signs-in on this till while online, with their role) also let that employee
/// sign in with their PIN when the till has no internet: [login] mints `offlogin.<payload>.<mac>` (payload.k = 'login'). Sales rung up on such a session carry it
/// and the server re-judges it when they sync (employee still there, active, same PIN; capped to cashier, so it can never approve anything).
///
/// Limits: only managers who PIN-signed-in on THIS device while online can approve offline; a PIN change or deactivation is learned at the next
/// refresh (the verifier is then removed). The device key lets this device mint approvals — so every one is audited and listed to the owner.
class OfflineApprovalService {
  OfflineApprovalService({QueueCipher? cipher, DateTime Function()? clock, int? iterations})
      : _cipher = cipher ?? AesGcmQueueCipher.shared,
        _clock = clock ?? DateTime.now,
        iterations = iterations ?? defaultIterations;

  static OfflineApprovalService shared = OfflineApprovalService(); // replaceable so a test can use a fixed key and a cheap iteration count
  static const defaultIterations = 150000;
  static const _prefsKey = 'pos_offline_approval_v1';
  static const maxAttempts = 5;
  static const lockMinutes = [5, 15, 60, 240];

  final QueueCipher _cipher;
  final DateTime Function() _clock;
  final int iterations;
  Map<String, dynamic>? _mem;

  // ── sealed state ──────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> _load() async {
    final cached = _mem;
    if (cached != null) return cached;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
      if (raw != null) return _mem = (jsonDecode(await _cipher.decrypt(raw)) as Map).cast<String, dynamic>();
    } catch (_) {/* damaged / key lost → start empty: managers must sign in online once more */}
    return _mem = {'verifiers': <String, dynamic>{}, 'locks': <String, dynamic>{}, 'outbox': <dynamic>[]};
  }

  Future<void> _save(Map<String, dynamic> s) async {
    _mem = s;
    await (await SharedPreferences.getInstance()).setString(_prefsKey, await _cipher.encrypt(jsonEncode(s)));
  }

  Map<String, dynamic> _verifiers(Map<String, dynamic> s) => (s['verifiers'] as Map).cast<String, dynamic>();
  Map<String, dynamic> _locks(Map<String, dynamic> s) => (s['locks'] as Map).cast<String, dynamic>();

  Future<Uint8List> _derive(String pin, List<int> salt, int rounds) async {
    final k = await Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: rounds, bits: 256).deriveKeyFromPassword(password: pin, nonce: salt);
    return Uint8List.fromList(await k.extractBytes());
  }

  static bool _same(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a[i] ^ b[i];
    }
    return d == 0;
  }

  String _key(String email) => email.trim().toLowerCase();

  // ── feeding it (online) ───────────────────────────────────────────────────
  /// A manager just PIN-signed-in online: remember how to check their PIN offline. [pinVersion] stays unknown until [applyApproverList].
  Future<void> rememberManager({required String storeId, required String employeeId, required String email, required String name, required String pin}) =>
      rememberEmployee(storeId: storeId, employeeId: employeeId, email: email, name: name, pin: pin, role: 'manager');

  /// Any employee just PIN-signed-in online (FIX-10): remember how to check their PIN offline — for sign-in; only a manager's can also approve.
  Future<void> rememberEmployee({required String storeId, required String employeeId, required String email, required String name, required String pin, required String role}) async {
    final s = await _load();
    final salt = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    _verifiers(s)[employeeId] = {
      'storeId': storeId, 'email': _key(email), 'name': name, 'role': role, 'salt': base64Encode(salt), 'iter': iterations,
      'hash': base64Encode(await _derive(pin, salt, iterations)), 'pinVersion': null,
    };
    _locks(s).remove(employeeId);
    await _save(s);
  }

  /// The server's current list of employees (and this device's key). Verifiers of anyone deactivated, removed or whose PIN changed are DELETED;
  /// a changed role is kept up to date (only a current manager can approve). Returns how many were removed.
  Future<int> applyApproverList({required String storeId, required String deviceKey, required List<Map<String, dynamic>> approvers}) async {
    final s = await _load();
    final v = _verifiers(s);
    var removed = 0;
    for (final id in v.keys.toList()) {
      final mine = (v[id] as Map).cast<String, dynamic>();
      if (mine['storeId'] != storeId) continue;
      final srv = approvers.where((a) => a['employeeId'] == id).firstOrNull;
      final gone = srv == null || srv['active'] != true;
      final changed = srv != null && mine['pinVersion'] != null && mine['pinVersion'] != srv['pinVersion'];
      if (gone || changed) {
        v.remove(id);
        _locks(s).remove(id);
        removed++;
      } else {
        if (mine['pinVersion'] == null) mine['pinVersion'] = srv['pinVersion'];
        if (srv['role'] is String) mine['role'] = srv['role']; // a demoted manager can still sign in, but can no longer approve
      }
    }
    s['deviceKey:$storeId'] = deviceKey;
    await _save(s);
    return removed;
  }

  /// This device was revoked / reset: nothing may approve any more.
  Future<void> wipe() async {
    _mem = null;
    await (await SharedPreferences.getInstance()).remove(_prefsKey);
  }

  static bool _isManager(Map v) => (v['role'] ?? 'manager') == 'manager'; // verifiers stored before FIX-10 were managers only

  /// Is there a manager who can approve offline on this till?
  Future<bool> hasVerifiers(String storeId) async => _verifiers(await _load()).values.any((e) => (e as Map)['storeId'] == storeId && _isManager(e));

  /// Has this employee ever signed in here while online (so an offline sign-in is possible)?
  Future<bool> canLoginOffline(String storeId, String email) async {
    final s = await _load();
    return s['deviceKey:$storeId'] != null && _verifiers(s).values.any((e) => (e as Map)['storeId'] == storeId && e['email'] == _key(email) && e['pinVersion'] != null);
  }

  // ── approving / signing in (offline) ──────────────────────────────────────
  Future<OfflineApprovalResult> approve({required String storeId, required String email, required String pin}) => _check(storeId: storeId, email: email, pin: pin, login: false);

  /// FIX-10: an employee signs in with their PIN while the server is out of reach. Same verifier, same per-employee lockout as approvals.
  Future<OfflineApprovalResult> login({required String storeId, required String email, required String pin}) => _check(storeId: storeId, email: email, pin: pin, login: true);

  Future<OfflineApprovalResult> _check({required String storeId, required String email, required String pin, required bool login}) async {
    final s = await _load();
    final entry = _verifiers(s).entries.where((e) => (e.value as Map)['storeId'] == storeId && (e.value as Map)['email'] == _key(email) && (login || _isManager(e.value as Map))).firstOrNull;
    final deviceKey = s['deviceKey:$storeId'] as String?;
    if (entry == null || deviceKey == null || (entry.value as Map)['pinVersion'] == null) return const OfflineApprovalResult.noVerifier();
    final id = entry.key;
    final v = (entry.value as Map).cast<String, dynamic>();
    final now = _clock();
    final lock = (_locks(s)[id] as Map?)?.cast<String, dynamic>() ?? {'fails': 0, 'until': 0, 'level': 0};
    final until = DateTime.fromMillisecondsSinceEpoch((lock['until'] as num).toInt());
    if (until.isAfter(now)) return OfflineApprovalResult.locked(until);

    final got = await _derive(pin, base64Decode(v['salt'] as String), (v['iter'] as num).toInt());
    if (_same(got, base64Decode(v['hash'] as String))) {
      _locks(s).remove(id);
      await _save(s);
      final nonce = base64UrlEncode(List<int>.generate(12, (_) => Random.secure().nextInt(256))).replaceAll('=', '');
      final payload = base64Url.encode(utf8.encode(jsonEncode({'e': id, 's': storeId, 't': now.millisecondsSinceEpoch, 'n': nonce, 'p': v['pinVersion'], if (login) 'k': 'login'}))).replaceAll('=', '');
      final mac = hashing.Hmac(hashing.sha256, base64Decode(deviceKey)).convert(utf8.encode(payload));
      return OfflineApprovalResult.approved(
        token: '${login ? 'offlogin' : 'offapp'}.$payload.${base64Url.encode(mac.bytes).replaceAll('=', '')}',
        employeeId: id,
        name: v['name'] as String? ?? '',
        role: v['role'] as String? ?? 'manager',
      );
    }
    final fails = (lock['fails'] as num).toInt() + 1;
    if (fails >= maxAttempts) {
      final level = (lock['level'] as num).toInt();
      final mins = lockMinutes[min(level, lockMinutes.length - 1)];
      final end = now.add(Duration(minutes: mins));
      _locks(s)[id] = {'fails': 0, 'until': end.millisecondsSinceEpoch, 'level': level + 1};
      await _save(s);
      return OfflineApprovalResult.locked(end);
    }
    _locks(s)[id] = {...lock, 'fails': fails};
    await _save(s);
    return OfflineApprovalResult.wrong(maxAttempts - fails);
  }

  // ── reports of approvals that covered something with no queue row (a reprint) ──
  Future<void> queueReport(Map<String, dynamic> report) async {
    final s = await _load();
    (s['outbox'] as List).add(report);
    await _save(s);
  }

  Future<List<Map<String, dynamic>>> pendingReports() async => [for (final e in (await _load())['outbox'] as List) (e as Map).cast<String, dynamic>()];

  Future<void> dropReports(int count) async {
    final s = await _load();
    (s['outbox'] as List).removeRange(0, count.clamp(0, (s['outbox'] as List).length));
    await _save(s);
  }
}

class OfflineApprovalResult {
  const OfflineApprovalResult._(this.kind, {this.token, this.employeeId, this.name, this.role, this.lockedUntil, this.attemptsLeft});
  const OfflineApprovalResult.approved({required String token, required String employeeId, required String name, String role = 'manager'}) : this._('approved', token: token, employeeId: employeeId, name: name, role: role);
  const OfflineApprovalResult.wrong(int left) : this._('wrong', attemptsLeft: left);
  const OfflineApprovalResult.locked(DateTime until) : this._('locked', lockedUntil: until);
  const OfflineApprovalResult.noVerifier() : this._('none');

  final String kind;
  final String? token;
  final String? employeeId;
  final String? name;
  final String? role;
  final DateTime? lockedUntil;
  final int? attemptsLeft;
  bool get ok => kind == 'approved';

  String message(DateTime now) {
    switch (kind) {
      case 'wrong':
        return 'Wrong PIN. $attemptsLeft ${attemptsLeft == 1 ? 'try' : 'tries'} left.';
      case 'locked':
        final m = lockedUntil!.difference(now).inMinutes + 1;
        return 'Too many wrong PINs. This manager is locked for about $m min.';
      case 'none':
        return 'No internet, and this manager has not signed in on this till while online yet. Connect once and sign in as the manager.';
      default:
        return '';
    }
  }
}
