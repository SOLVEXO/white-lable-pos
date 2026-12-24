import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/data/services/offline_approval_service.dart';
import 'package:solvexo_pos/app/modules/pos_home/widgets/manager_approval_sheet.dart';

/// The outcome of asking to reprint: go ahead (with the server's number, or null when it could not be recorded offline), or stop with words.
/// G4.9: [original] = the server recorded this print as the document's ORIGINAL (its first print) — no reprint number, no PIN.
typedef ReprintGo = ({bool ok, int? number, String? message, bool original});

/// G4.8: every reprint (receipt, tax invoice, credit note) goes through here first.
///   · online: the server records it and answers the number ("REPRINT #n"); when the store requires a PIN and the caller is a cashier it answers
///     POS_APPROVAL_REQUIRED → a manager enters their PIN → recorded with the manager's token;
///   · offline: a store that requires a PIN refuses (nothing can be recorded or approved), otherwise the till prints "COPY" as before.
/// G4.9: [kind] — the documents screen asks for `original` on a document's first print; the server decides and the answer is printed.
class ReprintGate {
  ReprintGate({PosRepository? repository, Future<String?> Function(String reason)? askManager, OfflineApprovalService? approvals})
    : _repo = repository ?? PosRepository(),
      _approvals = approvals,
      _askManager = askManager ?? ((r) => ManagerApproval.request(reason: r, repository: repository));

  final PosRepository _repo;
  final OfflineApprovalService? _approvals;
  final Future<String?> Function(String reason) _askManager;

  Future<ReprintGo> record({required String storeId, required String documentType, required String documentId, required bool requirePinCached, String? kind}) async {
    var r = await _repo.recordReprint(storeId, documentType: documentType, documentId: documentId, kind: kind);
    if (r.success) return (ok: true, number: r.reprintNumber, message: null, original: r.kind == 'original');
    if (r.code == 'POS_APPROVAL_REQUIRED') {
      final token = await _askManager('This store needs a manager to approve reprints.');
      if (token == null) return (ok: false, number: null, message: 'Reprint cancelled: a manager did not approve it.'.tr, original: false);
      r = await _repo.recordReprint(storeId, documentType: documentType, documentId: documentId, approverToken: token, kind: kind);
      if (r.success) return (ok: true, number: r.reprintNumber, message: null, original: r.kind == 'original');
      return (ok: false, number: null, message: r.code == 'POS_APPROVAL_REQUIRED' ? 'That PIN is not a manager\'s. Reprint not approved.'.tr : (r.message ?? 'Could not record the reprint.'.tr), original: false);
    }
    if (r.code == null && r.message == null) {
      // no connection: nothing can be recorded
      if (requirePinCached) {
        // L2.3: a manager approves on this till (checked against the sealed verifier); the approval is reported to the server when online
        final token = await _askManager('This store needs a manager to approve reprints.');
        if (token == null) return (ok: false, number: null, message: 'Reprint cancelled: a manager did not approve it.'.tr, original: false);
        if (token.startsWith('offapp.')) {
          await (_approvals ?? OfflineApprovalService.shared).queueReport({'token': token, 'at': DateTime.now().toUtc().toIso8601String(), 'purpose': 'reprint', 'documentType': documentType, 'documentId': documentId});
          return (ok: true, number: null, message: null, original: false);
        }
        return (ok: false, number: null, message: 'Reprints need a manager\'s approval and an internet connection in this store. Try again when online.'.tr, original: false);
      }
      return (ok: true, number: null, message: null, original: false);
    }
    return (ok: false, number: null, message: r.message ?? 'Could not record the reprint.'.tr, original: false);
  }
}
