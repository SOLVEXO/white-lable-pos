import 'package:solvexo_pos/utils/sale_ledger.dart';

/// L2.2 — the rules of a return / exchange made WITHOUT the server, from the on-device sale ledger. Pure: everything it needs is passed in.
/// The server re-checks every rule when the row syncs (and the credit: `expectedCreditMinor`); this only decides what the till may do right now and
/// says plainly when the internet is needed. It never pays out a number the server has not confirmed: a cash refund is handed over now, and if the
/// server later disagrees the row is parked for a manager.

/// The store's return settings as the till last saw them (cached with the POS settings) and who is signed in.
class OfflineReturnRules {
  const OfflineReturnRules({required this.cashierReturnsEnabled, this.returnApprovalAboveMinor, this.returnApprovalAfterDays, required this.isManager, this.keepDays = 30});
  final bool cashierReturnsEnabled, isManager;
  final int? returnApprovalAboveMinor, returnApprovalAfterDays;

  /// How long the ledger keeps a sale — also the longest a sale can be returned offline.
  final int keepDays;
}

class OfflineReturnPlan {
  const OfflineReturnPlan({required this.sale, required this.qty, required this.creditMinor, required this.parts, required this.needs});
  final LedgerSale sale;
  final Map<int, int> qty;
  final int creditMinor;
  final List<({int index, int qty, LineMoney money})> parts;

  /// Reasons a manager must approve (server codes): `store_requires_manager`, `amount_above_limit`, `too_many_days_since_sale`, `no_original_receipt`.
  final List<String> needs;
}

const _needsOnline = 'NEEDS_INTERNET';

class OfflineReturnPlanner {
  /// Works out the credit for [qty] (line index → units) and checks what can be done offline. Throws [LedgerRefusal] with a plain message.
  /// For an [exchangeNewTotalMinor] (the new items' total) the direction decides which legs are needed: the customer pays the difference (cash),
  /// or the store pays it back (cash only when the original was all cash).
  static OfflineReturnPlan plan(
    LedgerSale sale,
    Map<int, int> qty, {
    required OfflineReturnRules rules,
    required DateTime now,
    bool receiptPresented = true,
    int? exchangeNewTotalMinor,
  }) {
    if (now.difference(sale.createdAt).inDays >= rules.keepDays) {
      throw LedgerRefusal('LEDGER_TOO_OLD', 'This sale is older than ${rules.keepDays} days — the till no longer keeps its details. Connect to the internet to return it.');
    }
    if (sale.fullyReturned) throw LedgerRefusal('RETURN_ALREADY_DONE', 'Everything on this sale has already been returned.');
    if (qty.values.every((q) => q <= 0)) throw LedgerRefusal('RETURN_EMPTY', 'Choose what is coming back.');
    final methods = sale.tenders.map((t) => t.method).toSet();
    if (methods.contains('raast_qr')) throw LedgerRefusal(_needsOnline, 'This sale was paid by QR — it can only be returned with the internet.');
    if (methods.contains('store_credit')) throw LedgerRefusal(_needsOnline, 'Part of this sale was paid with store credit — it can only be returned with the internet.');
    final exchange = exchangeNewTotalMinor != null;
    final c = sale.credit(qty);
    final allCash = sale.paidAllCash;
    if (!exchange && !allCash) {
      throw LedgerRefusal(_needsOnline, 'This sale was paid by card, bank or another method — its refund goes back to that method, which needs the internet. A cash sale can be returned offline.');
    }
    if (exchange && exchangeNewTotalMinor < c.creditMinor && !allCash) {
      throw LedgerRefusal(_needsOnline, 'The new items cost less than the returned ones and the sale was not paid in cash — paying the difference back to the card or bank needs the internet. Add items until the customer owes money, or connect.');
    }
    final needs = <String>[
      if (!rules.cashierReturnsEnabled) 'store_requires_manager',
      if (rules.returnApprovalAboveMinor != null && c.creditMinor > rules.returnApprovalAboveMinor!) 'amount_above_limit',
      if (rules.returnApprovalAfterDays != null && now.difference(sale.createdAt).inDays > rules.returnApprovalAfterDays!) 'too_many_days_since_sale',
      if (!receiptPresented) 'no_original_receipt',
    ];
    if (needs.isNotEmpty && !rules.isManager) {
      throw LedgerRefusal('RETURN_NEEDS_MANAGER', 'A manager must approve this ${exchange ? 'exchange' : 'return'} (${describeNeeds(needs)}). A manager has to sign in on this till with their PIN first — approval cannot be checked without the internet from here.');
    }
    return OfflineReturnPlan(sale: sale, qty: {for (final e in qty.entries) if (e.value > 0) e.key: e.value}, creditMinor: c.creditMinor, parts: c.parts, needs: needs);
  }

  static String describeNeeds(List<String> needs) => needs
      .map((n) => switch (n) {
            'store_requires_manager' => 'only managers may return',
            'amount_above_limit' => 'above the return limit',
            'too_many_days_since_sale' => 'too long since the sale',
            'no_original_receipt' => 'no receipt shown',
            _ => n,
          })
      .join(', ');

  /// The messages for the codes a replay can come back with — shown on the Needs-attention row.
  static String syncMessage(String? code, String fallback) => switch (code) {
        'CREDIT_MISMATCH' => 'The server worked out a different credit than this till did. Nothing was changed on the server — a manager must check this return.',
        'ORIGINAL_NOT_SYNCED' => 'Waiting for the original sale to reach the server.',
        _ => fallback,
      };
}
