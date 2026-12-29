import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/repositories/pos_device_repository.dart';
import 'package:solvexo_pos/app/data/services/push_service.dart';
import 'package:solvexo_pos/core/design/design.dart';

/// Settings → Notifications: "Push: ready / not configured" (the server's FCM credentials, never their contents) and — for an owner / manager —
/// "Send test notification", a harmless push to THIS till so push can be tested without a website order.
class NotificationsSection extends StatefulWidget {
  const NotificationsSection({super.key, required this.canManage, this.repository, this.appProjectId});
  final bool canManage;
  final PosDeviceRepository? repository;

  /// The Firebase project this app was built for; a server using another one can never reach this till.
  final String? appProjectId;

  @override
  State<NotificationsSection> createState() => _NotificationsSectionState();
}

class _NotificationsSectionState extends State<NotificationsSection> {
  late final PosDeviceRepository _repo = widget.repository ?? PosDeviceRepository();
  PushStatus? _status;
  bool _loading = true;
  bool _sending = false;
  String? _result;
  bool _resultOk = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!widget.canManage) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    final s = await _repo.pushStatus();
    if (!mounted) return;
    setState(() {
      _status = s;
      _loading = false;
    });
  }

  ({String text, StatusTone tone}) get _line {
    if (_loading) return (text: 'Checking…'.tr, tone: StatusTone.neutral);
    final s = _status;
    if (s == null) return (text: 'Push status could not be read.'.tr, tone: StatusTone.warning);
    if (!s.ready) return (text: 'Push: not configured'.tr, tone: StatusTone.danger);
    if (widget.appProjectId != null && s.projectId != null && s.projectId != widget.appProjectId) {
      return (text: 'Push: the server uses another Firebase project'.tr, tone: StatusTone.danger);
    }
    if (!s.deviceRegistered) return (text: 'Push: this till is not registered yet'.tr, tone: StatusTone.warning);
    return (text: 'Push: ready'.tr, tone: StatusTone.success);
  }

  String _lastPushText(PushLogEntry e) {
    final who = e.orderNumber == null ? e.type : '#${e.orderNumber}';
    final errs = e.errorCodes.isEmpty ? '' : ' · ${e.errorCodes.join(', ')}';
    return '@a0 · @a1 of @a2 tills accepted@a3'.trParams({'a0': who, 'a1': '${e.accepted}', 'a2': '${e.targeted}', 'a3': errs});
  }

  Future<void> _sendTest() async {
    final before = PushService.maybe?.testReceived.value ?? 0;
    setState(() {
      _sending = true;
      _result = null;
    });
    final r = await _repo.sendTestPush();
    if (!mounted) return;
    setState(() {
      _sending = false;
      _resultOk = r.sent;
      _result = r.sent ? 'Test sent. It should arrive in a moment.'.tr : 'The test could not be sent (@a0).'.trParams({'a0': r.error ?? '?'});
    });
    if (r.sent) _watchArrival(before);
  }

  /// While the app is open the push does not draw a banner (Android shows those only when the app is in the background): say it arrived.
  void _watchArrival(int before) {
    final push = PushService.maybe;
    if (push == null) return;
    late Worker w;
    w = ever<int>(push.testReceived, (n) {
      if (n > before && mounted) setState(() => _result = 'Test notification received'.tr);
      w.dispose();
    });
    Future<void>.delayed(const Duration(seconds: 30), w.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final line = _line;
    return AppSection('Notifications', [
      AppListRow(
        key: const Key('notifStatus'),
        icon: Icons.notifications_active_outlined,
        title: 'New online orders'.tr,
        subtitle: widget.canManage ? null : 'Alerts arrive on this till when an online order comes in.'.tr,
        trailing: widget.canManage ? StatusBadge(line.text, tone: line.tone, key: const Key('notifStatusBadge')) : null,
        onTap: widget.canManage ? _load : null,
      ),
      if (widget.canManage && (_status?.recent.isNotEmpty ?? false))
        AppListRow(
          key: const Key('notifLastPush'),
          icon: Icons.history_rounded,
          title: 'Last push from the server'.tr,
          subtitle: _lastPushText(_status!.recent.first),
          onTap: _load,
        ),
      if (widget.canManage)
        AppListRow(
          key: const Key('notifTest'),
          icon: Icons.send_rounded,
          title: 'Send test notification'.tr,
          subtitle: _result ?? 'Sends a harmless test to this till.'.tr,
          trailing: _sending ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          tone: _result == null ? StatusTone.accent : (_resultOk ? StatusTone.success : StatusTone.danger),
          onTap: _sending ? null : _sendTest,
        ),
    ]);
  }
}
