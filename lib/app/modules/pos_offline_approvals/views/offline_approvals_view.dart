import 'package:solvexo_pos/app/l10n/app_locale.dart';
import 'package:get/get.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:solvexo_pos/app/data/repositories/pos_repository.dart';
import 'package:solvexo_pos/app/modules/pos_inventory/views/inv_widgets.dart';
import 'package:solvexo_pos/core/design/design.dart';
import 'package:solvexo_pos/shared_prefrences/app_prefrences.dart';

/// L2.3 owner review: every approval a till gave WITHOUT internet (a manager's PIN checked on the till), newest first, as the server recorded it
/// when the sale / return / reprint synced. [load] is injectable for tests.
class OfflineApprovalsView extends StatefulWidget {
  const OfflineApprovalsView({super.key, this.load});
  final Future<List<Map<String, dynamic>>?> Function()? load;

  @override
  State<OfflineApprovalsView> createState() => _OfflineApprovalsViewState();
}

class _OfflineApprovalsViewState extends State<OfflineApprovalsView> {
  List<Map<String, dynamic>>? _rows;
  bool _failed = false;

  Future<List<Map<String, dynamic>>?> _fetch() async {
    final custom = widget.load;
    if (custom != null) return custom();
    final sid = await AppPreferences.getStoreId() ?? '';
    return (await PosRepository().offlineApprovalsReview(sid))?.items;
  }

  Future<void> _go() async {
    setState(() => _failed = false);
    final r = await _fetch();
    if (!mounted) return;
    setState(() {
      _rows = r;
      _failed = r == null;
    });
  }

  @override
  void initState() {
    super.initState();
    _go();
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return InvScaffold(
      title: 'Offline approvals'.tr,
      maxWidth: 900,
      body: _failed
          ? InvErrorState(message: 'Could not load the offline approvals. They need an internet connection.'.tr, onRetry: _go)
          : rows == null
          ? const Center(child: CircularProgressIndicator(key: Key('offlineApprovalsLoading')))
          : rows.isEmpty
          ? EmptyState(key: Key('offlineApprovalsEmpty'), icon: Icons.verified_user_outlined, title: 'None yet'.tr, message: 'No manager approved anything without internet.'.tr)
          : ListView(
              key: const Key('offlineApprovalsList'),
              padding: const EdgeInsets.fromLTRB(Space.s4, Space.s2, Space.s4, Space.s8),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s3),
                  child: Text(
                    'A manager\'s PIN was checked on the till itself because it had no connection. The server accepted each one only because that manager was active with the same PIN.'.tr,
                    style: context.type.caption.copyWith(color: context.palette.textSecondary),
                  ),
                ),
                for (final r in rows) _Row(r),
              ],
            ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.r);
  final Map<String, dynamic> r;

  @override
  Widget build(BuildContext context) {
    final meta = (r['metadata'] as Map?)?.cast<String, dynamic>() ?? const {};
    final when = DateTime.tryParse('${meta['at'] ?? r['createdAt']}')?.toLocal();
    final what = meta['for'] ?? meta['purpose'] ?? 'approval';
    return ListTile(
      key: Key('offlineApproval_${r['_id']}'),
      leading: const Icon(Icons.verified_user_outlined),
      title: Text('Manager ${r['employeeId'] ?? ''}'.trim()),
      subtitle: Text('$what · till ${meta['deviceId'] ?? '—'}'),
      trailing: Text(when == null ? '' : localDigits(DateFormat('d MMM, HH:mm').format(when)), style: context.type.caption),
    );
  }
}
