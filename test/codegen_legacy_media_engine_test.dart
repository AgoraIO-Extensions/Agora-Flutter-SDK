import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine/src/binding/agora_media_engine_impl.dart'
    as binding;
import 'package:agora_rtc_engine/src/impl/agora_media_engine_impl_override.dart'
    as implementation;
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_method_channel/iris_method_channel.dart';

class _Channel implements IrisMethodChannel {
  final calls = <IrisMethodCall>[];
  final registered = <ScopedEvent>[];
  final unregistered = <ScopedEvent>[];
  CallApiResult result = CallApiResult(data: {'result': 0}, irisReturnCode: 0);

  @override
  Future<CallApiResult> registerEventHandler(
      ScopedEvent event, String params) async {
    registered.add(event);
    return result;
  }

  @override
  Future<CallApiResult> unregisterEventHandler(
      ScopedEvent event, String params) async {
    unregistered.add(event);
    return result;
  }

  @override
  Future<CallApiResult> invokeMethod(IrisMethodCall call) async {
    calls.add(call);
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected native operation: ${invocation.memberName}');
}

// Compiling this old-consumer call is part of the public contract check. The
// lifecycle operation itself is covered by the existing observer implementation.
void unregisterFromPublicInterface(
        MediaEngine engine, FaceInfoObserver observer) =>
    engine.unregisterFaceInfoObserver(observer);

void main() {
  const config = LoopbackAudioTrackConfig(appName: 'fixture-app', volume: 37);

  test('the restored public face unregister uses the existing observer path',
      () {
    final channel = _Channel();
    final MediaEngine engine = implementation.MediaEngineImpl.create(channel);
    const observer = FaceInfoObserver();
    engine.registerFaceInfoObserver(observer);
    unregisterFromPublicInterface(engine, observer);
    expect(channel.registered.single.registerName,
        'MediaEngine_registerFaceInfoObserver');
    expect(channel.unregistered.single.unregisterName,
        'MediaEngine_unregisterFaceInfoObserver');
    expect(channel.registered.single.handler,
        equals(channel.unregistered.single.handler));
    expect(channel.calls, isEmpty);
  });

  test('loopback creation still returns the track ID once', () async {
    final channel = _Channel()
      ..result = CallApiResult(data: {'result': 71}, irisReturnCode: 0);
    final MediaEngine engine = binding.MediaEngineImpl(channel);
    expect(await engine.createLoopbackAudioTrack(config), 71);
    expect(
        channel.calls.single.funcName, 'MediaEngine_createLoopbackAudioTrack');
  });

  test('the legacy positional update retains its integer result', () async {
    final channel = _Channel();
    final MediaEngine engine = binding.MediaEngineImpl(channel);
    final Future<int> update =
        engine.updateLoopbackAudioTrackConfig(71, config);
    expect(await update, 0);
    expect(channel.calls.single.funcName,
        'MediaEngine_updateLoopbackAudioTrackConfig');
    expect(jsonDecode(channel.calls.single.params), {
      'trackId': 71,
      'config': {'appName': 'fixture-app', 'volume': 37},
    });
  });

  test('legacy destroy retains its integer result', () async {
    final channel = _Channel();
    final MediaEngine engine = binding.MediaEngineImpl(channel);
    final Future<int> destroy = engine.destroyLoopbackAudioTrack(71);
    expect(await destroy, 0);
    expect(
        channel.calls.single.funcName, 'MediaEngine_destroyLoopbackAudioTrack');
    expect(jsonDecode(channel.calls.single.params), {'trackId': 71});
  });

  for (final operation in ['update', 'destroy']) {
    test('$operation preserves native rejection without a second call',
        () async {
      final channel = _Channel()
        ..result = CallApiResult(data: {'result': -7}, irisReturnCode: 0);
      final MediaEngine engine = binding.MediaEngineImpl(channel);
      final request = operation == 'update'
          ? engine.updateLoopbackAudioTrackConfig(71, config)
          : engine.destroyLoopbackAudioTrack(71);
      await expectLater(request,
          throwsA(isA<AgoraRtcException>().having((e) => e.code, 'code', -7)));
      expect(channel.calls.length, 1);
    });
  }

  test('Iris transport errors are retained without retry', () async {
    final channel = _Channel()
      ..result = CallApiResult(data: {'result': 0}, irisReturnCode: -4);
    final MediaEngine engine = binding.MediaEngineImpl(channel);
    await expectLater(engine.destroyLoopbackAudioTrack(71),
        throwsA(isA<AgoraRtcException>().having((e) => e.code, 'code', -4)));
    expect(channel.calls.length, 1);
  });

  test('the historical disconnected spelling aliases the same native value',
      () {
    // ignore: deprecated_member_use_from_same_package
    final legacy = LocalVideoStreamError
        .localVideoStreamReasonScreenCaptureDisplayDiscnnected;
    final corrected = LocalVideoStreamError
        .localVideoStreamReasonScreenCaptureDisplayDisconnected;
    expect(legacy, same(corrected));
    expect(legacy.value(), 30);
    expect(LocalVideoStreamErrorExt.fromValue(30), same(corrected));
  });

  test('legacy loopback enum names retain their values and JSON contract', () {
    // ignore: deprecated_member_use_from_same_package
    final legacy = [
      LoopbackAudioTrackType.lookbackSystem,
      LoopbackAudioTrackType.lookbackSystemExcludeSelf,
      LoopbackAudioTrackType.lookbackApplication,
    ];
    expect(LoopbackAudioTrackType.values.length, 3);
    for (var value = 0; value < legacy.length; value++) {
      expect(legacy[value], same(LoopbackAudioTrackType.values[value]));
      expect(legacy[value].value(), value);
      expect(LoopbackAudioTrackTypeExt.fromValue(value), same(legacy[value]));
      expect(LoopbackAudioTrackConfig(loopbackType: legacy[value]).toJson(),
          {'loopbackType': value});
    }
  });
}
