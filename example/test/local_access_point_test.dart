import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/examples/basic/local_access_point/local_access_point.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Engine extends Fake implements RtcEngine {
  final calls = <String>[];
  RtcEngineEventHandler? handler;
  LocalAccessPointConfiguration? accessPoint;
  Completer<void>? initialization;
  int releases = 0;

  @override
  Future<void> initialize(RtcEngineContext context) async {
    calls.add('initialize');
    await initialization?.future;
  }

  @override
  void registerEventHandler(RtcEngineEventHandler eventHandler) {
    handler = eventHandler;
  }

  @override
  void unregisterEventHandler(RtcEngineEventHandler eventHandler) {}

  @override
  Future<void> setLocalAccessPoint(LocalAccessPointConfiguration config) async {
    calls.add('setLocalAccessPoint');
    accessPoint = config;
  }

  @override
  Future<void> joinChannel({
    required String token,
    required String channelId,
    required int uid,
    required ChannelMediaOptions options,
  }) async {
    calls.add('join:$channelId:$uid');
  }

  @override
  Future<void> leaveChannel({LeaveChannelOptions? options}) async {
    calls.add('leave');
  }

  @override
  Future<void> release({bool sync = false}) async {
    calls.add('release');
    releases++;
  }
}

Future<void> _fill(WidgetTester tester, {String ips = '192.0.2.1, 192.0.2.2'}) async {
  await tester.enterText(find.byKey(const ValueKey('App ID')), 'test-app');
  await tester.enterText(find.byKey(const ValueKey('Channel')), 'pcu-test');
  await tester.enterText(find.byKey(const ValueKey('UID')), '4');
  await tester.enterText(
      find.byKey(const ValueKey('AP IPs (comma or whitespace separated)')), ips);
}

Future<void> _press(WidgetTester tester, String key) async {
  final button = find.byKey(ValueKey(key));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('rejects AP ports before creating an engine', (tester) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var created = false;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: LocalAccessPoint(
      engineFactory: () {
        created = true;
        return _Engine();
      },
    ))));
    await _fill(tester, ips: '192.0.2.1:4701');
    await _press(tester, 'join');
    expect(created, isFalse);
    expect(find.text('Enter bare IP addresses without scheme or port'), findsOneWidget);
  });

  testWidgets('applies LocalOnly before join and handles real PCU callback and retry',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final first = _Engine();
    final second = _Engine();
    var created = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: LocalAccessPoint(
      engineFactory: () => [first, second][created++],
    ))));
    await _fill(tester);
    await _press(tester, 'join');
    expect(first.calls, ['initialize', 'setLocalAccessPoint', 'join:pcu-test:4']);
    expect(first.accessPoint!.ipList, ['192.0.2.1', '192.0.2.2']);
    expect(first.accessPoint!.ipListSize, 2);
    expect(first.accessPoint!.mode, LocalProxyMode.localOnly);
    expect(find.text('onJoinChannelSuccess received: false'), findsOneWidget);
    expect(find.text('Status: Join requested; waiting for callbacks'), findsOneWidget);
    expect(tester.widget<TextFormField>(find.byKey(const ValueKey('UID'))).enabled, isFalse);
    final oldHandler = first.handler!;
    oldHandler.onConnectionStateChanged!(
      const RtcConnection(channelId: 'pcu-test', localUid: 4),
      ConnectionStateType.connectionStateFailed,
      ConnectionChangedReasonType.connectionChangedPcuExceeded,
    );
    await tester.pump();
    expect(find.text('PCU callback (state=5, reason=25) observed: true'), findsOneWidget);
    expect(find.text('onJoinChannelSuccess received: false'), findsOneWidget);
    await _press(tester, 'reset');
    expect(first.calls.sublist(3), ['leave', 'release']);
    await _press(tester, 'join');
    expect(created, 2);
    // Late events from a released engine must not contaminate the new attempt.
    oldHandler.onConnectionStateChanged!(
      const RtcConnection(channelId: 'pcu-test', localUid: 4),
      ConnectionStateType.connectionStateFailed,
      ConnectionChangedReasonType.connectionChangedPcuExceeded,
    );
    second.handler!.onJoinChannelSuccess!(
        const RtcConnection(channelId: 'pcu-test', localUid: 4), 10);
    await tester.pump();
    expect(find.text('PCU callback (state=5, reason=25) observed: false'), findsOneWidget);
    expect(find.text('onJoinChannelSuccess received: true'), findsOneWidget);
    await _press(tester, 'reset');
    expect(second.releases, 1);
  });

  testWidgets('back during initialization waits for cleanup and never joins',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = _Engine()..initialization = Completer<void>();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('Home')),
    ));
    unawaited(navigator.currentState!.push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(body: LocalAccessPoint(engineFactory: () => engine)),
    )));
    await tester.pumpAndSettle();
    await _fill(tester);
    await _press(tester, 'join');
    unawaited(navigator.currentState!.maybePop());
    await tester.pump();
    engine.initialization!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(engine.calls, ['initialize', 'leave', 'release']);
    expect(engine.releases, 1);
  });
}
