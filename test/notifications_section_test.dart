import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:solvexo_pos/app/data/repositories/pos_device_repository.dart';
import 'package:solvexo_pos/app/data/services/push_service.dart';
import 'package:solvexo_pos/app/modules/pos_settings/widgets/notifications_section.dart';
import 'package:solvexo_pos/core/design/design.dart';

class _Repo extends PosDeviceRepository {
  _Repo(this.status, {this.sent = true, this.error});
  PushStatus? status;
  bool sent;
  String? error;
  int tests = 0;
  @override
  Future<PushStatus?> pushStatus() async => status;
  @override
  Future<({bool sent, String? error})> sendTestPush() async {
    tests++;
    return (sent: sent, error: error);
  }
}

Future<void> _pump(WidgetTester t, _Repo r, {bool manage = true, String? project = 'proj-a'}) async {
  Get.testMode = true;
  await t.pumpWidget(GetMaterialApp(theme: AppTheme.light, home: Scaffold(body: SingleChildScrollView(child: NotificationsSection(key: UniqueKey(), canManage: manage, repository: r, appProjectId: project)))));
  await t.pump();
  await t.pump();
}

String _badge(WidgetTester t) => (t.widget(find.byKey(const Key('notifStatusBadge'))) as StatusBadge).label;

void main() {
  testWidgets('ready: server can send, project matches, this till registered', (t) async {
    await _pump(t, _Repo(const PushStatus(configured: true, ready: true, projectId: 'proj-a', deviceRegistered: true)));
    expect(_badge(t), 'Push: ready');
  });
  testWidgets('not configured on the server', (t) async {
    await _pump(t, _Repo(const PushStatus(configured: false, ready: false, problem: 'x')));
    expect(_badge(t), 'Push: not configured');
  });
  testWidgets('server on another Firebase project, and till not registered', (t) async {
    await _pump(t, _Repo(const PushStatus(configured: true, ready: true, projectId: 'other', deviceRegistered: true)));
    expect(_badge(t), 'Push: the server uses another Firebase project');
    await _pump(t, _Repo(const PushStatus(configured: true, ready: true, projectId: 'proj-a')));
    expect(_badge(t), 'Push: this till is not registered yet');
  });
  testWidgets('unreadable status never blocks the screen', (t) async {
    await _pump(t, _Repo(null));
    expect(_badge(t), 'Push status could not be read.');
  });
  testWidgets('Send test notification: calls the server and reports the result; a refusal shows the reason', (t) async {
    final r = _Repo(const PushStatus(configured: true, ready: true, projectId: 'proj-a', deviceRegistered: true));
    await _pump(t, r);
    await t.tap(find.byKey(const Key('notifTest')));
    await t.pump();
    await t.pump();
    expect(r.tests, 1);
    expect(find.text('Test sent. It should arrive in a moment.'), findsOneWidget);
    r.sent = false;
    r.error = 'PUSH_NOT_CONFIGURED';
    await t.tap(find.byKey(const Key('notifTest')));
    await t.pump();
    await t.pump();
    expect(find.text('The test could not be sent (PUSH_NOT_CONFIGURED).'), findsOneWidget);
  });
  testWidgets('a test that arrives while the app is open is reported', (t) async {
    Get.testMode = true;
    Get.reset();
    final push = PushService(eligible: () => false);
    Get.put(push);
    final r = _Repo(const PushStatus(configured: true, ready: true, projectId: 'proj-a', deviceRegistered: true));
    await _pump(t, r);
    await t.tap(find.byKey(const Key('notifTest')));
    await t.pump();
    await t.pump();
    push.testReceived.value++;
    await t.pump();
    expect(find.text('Test notification received'), findsOneWidget);
    await t.pump(const Duration(seconds: 31));
    Get.reset();
  });
  testWidgets('a cashier sees the plain explanation and no status / test button', (t) async {
    await _pump(t, _Repo(null), manage: false);
    expect(find.byKey(const Key('notifTest')), findsNothing);
    expect(find.byKey(const Key('notifStatusBadge')), findsNothing);
    expect(find.text('New online orders'), findsOneWidget);
  });
}
