import 'package:solvexo_pos/app/data/services/server_capabilities.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// G6.7 — owner unlock without a password. What can go wrong, in the words the screen needs.
enum OwnerReauthProblem {
  /// the Google/Apple account is not the one that owns this store
  wrongAccount,

  /// the provider token was too old when it arrived
  stale,

  /// the provider token was already used
  reused,
  rateLimited,

  /// nothing came back (offline, timeout)
  network,

  /// the server does not know this way of unlocking (a backend older than release #2 / G6.7)
  olderServer,
  other,
}

class OwnerReauthResult {
  const OwnerReauthResult._(this.token, this.challengeToken, this.problem);
  const OwnerReauthResult.session(String token) : this._(token, null, null);
  const OwnerReauthResult.challenge(String challenge)
    : this._(null, challenge, null);
  const OwnerReauthResult.failed(OwnerReauthProblem problem)
    : this._(null, null, problem);

  /// the owner's JWT (in-memory only, like the password path)
  final String? token;

  /// the owner has two-factor on: finish with the code, exactly as after the password
  final String? challengeToken;
  final OwnerReauthProblem? problem;
}

class OwnerReauth {
  OwnerReauth._();

  /// The capabilities feature a backend lists once it accepts a Google/Apple token for owner unlock.
  static const feature = 'owner-reauth-google';

  static const wrongAccountMessage =
      "This isn't the Google account that owns this store";
  static const wrongAppleAccountMessage =
      "This isn't the Apple account that owns this store";
  static const olderServerMessage =
      'Owner access with Google needs the latest server version. Ask your Solvexo administrator to update it, or unlock with your password if you have one.';
  static const offlineMessage =
      'No internet connection. Unlocking owner access needs the internet to check it is you. Everything else on the till keeps working.';

  /// Pure: the answer of the server to a rejected provider unlock. A body without one of OUR codes (a 400 "email must be an e-mail" or a 404 from a
  /// backend that does not know the field) means an older backend.
  static OwnerReauthProblem classify(int? status, dynamic body) {
    final code = body is Map ? body['code'] : null;
    switch (code) {
      case 'OWNER_REAUTH_WRONG_ACCOUNT':
        return OwnerReauthProblem.wrongAccount;
      case 'OWNER_REAUTH_STALE':
        return OwnerReauthProblem.stale;
      case 'OWNER_REAUTH_REUSED':
        return OwnerReauthProblem.reused;
      case 'OWNER_REAUTH_RATE_LIMITED':
        return OwnerReauthProblem.rateLimited;
      case 'OWNER_REAUTH_NOT_ENABLED':
        return OwnerReauthProblem.olderServer;
      case 'OWNER_REAUTH_INVALID_TOKEN':
      case 'OWNER_REAUTH_INVALID_REQUEST':
        return OwnerReauthProblem.other;
    }
    if (status == 429) {
      return OwnerReauthProblem.rateLimited;
    }
    if (status == 400 || status == 404 || status == 401) {
      return OwnerReauthProblem.olderServer;
    }
    return OwnerReauthProblem.other;
  }

  /// Can this backend unlock with Google/Apple? Unknown (not probed yet) counts as yes — the probe runs when the screen opens and the answer
  /// to a real attempt is classified again.
  static bool serverSupports() {
    final r = ServerCapabilities.releaseTwo.value;
    if (r == null) {
      return true;
    }
    return r == true && ServerCapabilities.features.contains(feature);
  }

  /// The methods to offer, and whether the list is the server's own answer. Server list (cached from sign-in / the till's last refresh) first;
  /// otherwise how the owner signed in on this device; otherwise the password, as before this existed.
  static Future<({List<String> methods, bool authoritative})> resolve() async {
    final cached = await AppPreferences.getOwnerReauthMethods();
    if (cached != null && cached.isNotEmpty) {
      return (methods: cached, authoritative: true);
    }
    final signedInWith = await AppPreferences.getSignInMethod();
    if (signedInWith == 'google' || signedInWith == 'apple') {
      return (methods: [signedInWith!], authoritative: false);
    }
    return (methods: const ['password'], authoritative: false);
  }
}
