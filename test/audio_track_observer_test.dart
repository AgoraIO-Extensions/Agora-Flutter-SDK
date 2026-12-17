import 'dart:convert';

import 'package:agora_rtc_engine/src/agora_base.dart';
import 'package:agora_rtc_engine/src/agora_rtc_engine_ext.dart';
import 'package:agora_rtc_engine/src/impl/agora_media_engine_impl_override.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iris_method_channel/iris_method_channel.dart';

class _ObserverCall {
  _ObserverCall(this.event, this.params);
  final ScopedEvent event;
  final String params;
}

class _RecordingChannel implements IrisMethodChannel {
  final registrations = <_ObserverCall>[];
  final unregistrations = <_ObserverCall>[];
  final clearedScopes = <TypedScopedKey>[];
  final handlers = <EventLoopEventHandler>{};
  bool failNextRegistration = false;
  CallApiResult? nextRegistrationResult;
  CallApiResult? nextUnregistrationResult;

  @override
  Future<CallApiResult> registerEventHandler(
      ScopedEvent event, String params) async {
    if (failNextRegistration) {
      failNextRegistration = false;
      throw StateError('registration failed');
    }
    registrations.add(_ObserverCall(event, params));
    handlers.add(event.handler);
    final result = nextRegistrationResult;
    nextRegistrationResult = null;
    return result ??
        CallApiResult(irisReturnCode: 0, data: const {'result': 0});
  }

  @override
  Future<CallApiResult> unregisterEventHandler(
      ScopedEvent event, String params) async {
    unregistrations.add(_ObserverCall(event, params));
    handlers.remove(event.handler);
    final result = nextUnregistrationResult;
    nextUnregistrationResult = null;
    return result ??
        CallApiResult(irisReturnCode: 0, data: const {'result': 0});
  }

  @override
  Future<void> unregisterEventHandlers(TypedScopedKey scopedKey) async {
    clearedScopes.add(scopedKey);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _RecordingChannel channel;
  late MediaEngineImpl engine;
  late AudioTrackObserver observer;

  setUp(() {
    channel = _RecordingChannel();
    engine = ScopedObjects().putIfAbsent<MediaEngineImpl>(
        const TypedScopedKey(MediaEngineImpl),
        () => MediaEngineImpl.create(channel));
    observer = const AudioTrackObserver();
  });

  test('registers with the Iris API name and track id', () async {
    await engine.registerAudioTrackObserver(id: 7, observer: observer);
    final call = channel.registrations.single;
    expect(call.event.registerName,
        'MediaEngine_registerAudioTrackObserver_39ac049');
    expect(call.event.unregisterName,
        'MediaEngine_unregisterAudioTrackObserver_39ac049');
    expect(jsonDecode(call.params), {'id': 7});
  });

  test('deduplicates the same observer and id', () async {
    await engine.registerAudioTrackObserver(id: 7, observer: observer);
    await engine.registerAudioTrackObserver(id: 7, observer: observer);
    expect(channel.registrations, hasLength(1));
  });

  test('allows distinct Dart observers on the registered track', () async {
    final other = AudioTrackObserver(onAudioTrackVolumeIndication: (_, __) {});
    await engine.registerAudioTrackObserver(id: 7, observer: observer);
    await engine.registerAudioTrackObserver(id: 7, observer: other);
    expect(channel.handlers, hasLength(2));
  });

  test('rejects a second track without reusing the first native handler',
      () async {
    await engine.registerAudioTrackObserver(id: 7, observer: observer);
    await expectLater(
        engine.registerAudioTrackObserver(id: 8, observer: observer),
        throwsStateError);
    expect(channel.registrations, hasLength(1));
    await engine.unregisterAudioTrackObserver(id: 7, observer: observer);
    expect(jsonDecode(channel.unregistrations.single.params), {'id': 7});
  });

  test('wrong id does not unregister the active observer', () async {
    await engine.registerAudioTrackObserver(id: 7, observer: observer);
    await engine.unregisterAudioTrackObserver(id: 8, observer: observer);
    expect(channel.unregistrations, isEmpty);
    expect(channel.handlers, hasLength(1));
  });

  test('unregisters with the same identity and permits a new track', () async {
    await engine.registerAudioTrackObserver(id: 7, observer: observer);
    await engine.unregisterAudioTrackObserver(id: 7, observer: observer);
    expect(channel.unregistrations.single.event.handler,
        channel.registrations.single.event.handler);
    expect(jsonDecode(channel.unregistrations.single.params), {'id': 7});
    expect(channel.handlers, isEmpty);
    await engine.registerAudioTrackObserver(id: 8, observer: observer);
    expect(jsonDecode(channel.registrations.last.params), {'id': 8});
  });

  test('decodes volume callbacks and stops delivery after unregister',
      () async {
    final receivedIds = <int>[];
    final receivedLevels = <List<int>?>[];
    final callback =
        AudioTrackObserver(onAudioTrackVolumeIndication: (id, info) {
      receivedIds.add(id);
      receivedLevels.add(info.levels);
    });
    await engine.registerAudioTrackObserver(id: 7, observer: callback);
    void emit() {
      for (final handler in channel.handlers.toList()) {
        handler.handleEvent(
            'AudioTrackObserver_onAudioTrackVolumeIndication_9bd73f7',
            jsonEncode({
              'trackId': 7,
              'volumeInfo': {
                'channelCount': 2,
                'levels': [12, 34]
              }
            }),
            []);
      }
    }

    emit();
    expect(receivedIds, [7]);
    expect(receivedLevels, [
      [12, 34]
    ]);
    await engine.unregisterAudioTrackObserver(id: 7, observer: callback);
    emit();
    expect(receivedIds, [7]);
  });

  test('orders register and unregister calls without caller delays', () async {
    final registration =
        engine.registerAudioTrackObserver(id: 7, observer: observer);
    final unregistration =
        engine.unregisterAudioTrackObserver(id: 7, observer: observer);
    await Future.wait([registration, unregistration]);
    expect(channel.registrations, hasLength(1));
    expect(channel.unregistrations, hasLength(1));
    expect(channel.handlers, isEmpty);
  });

  test('a channel exception does not poison later operations', () async {
    channel.failNextRegistration = true;
    await expectLater(
        engine.registerAudioTrackObserver(id: 7, observer: observer),
        throwsStateError);
    await engine.registerAudioTrackObserver(id: 8, observer: observer);
    expect(jsonDecode(channel.registrations.single.params), {'id': 8});
  });

  for (final irisError in [true, false]) {
    test('failed registration result (iris=$irisError) permits a real retry',
        () async {
      channel.nextRegistrationResult = CallApiResult(
          irisReturnCode: irisError ? -2 : 0,
          data: {'result': irisError ? 0 : -3});
      await expectLater(
          engine.registerAudioTrackObserver(id: 7, observer: observer),
          throwsA(isA<AgoraRtcException>()
              .having((error) => error.code, 'code', irisError ? -2 : -3)));
      expect(channel.handlers, isEmpty);
      expect(jsonDecode(channel.unregistrations.single.params), {'id': 7});
      await engine.registerAudioTrackObserver(id: 8, observer: observer);
      expect(channel.registrations, hasLength(2));
      expect(jsonDecode(channel.registrations.last.params), {'id': 8});
    });

    test('failed unregistration result (iris=$irisError) preserves retry state',
        () async {
      await engine.registerAudioTrackObserver(id: 7, observer: observer);
      channel.nextUnregistrationResult = CallApiResult(
          irisReturnCode: irisError ? -2 : 0,
          data: {'result': irisError ? 0 : -3});
      await expectLater(
          engine.unregisterAudioTrackObserver(id: 7, observer: observer),
          throwsA(isA<AgoraRtcException>()));
      await expectLater(
          engine.registerAudioTrackObserver(id: 8, observer: observer),
          throwsStateError);
      await engine.unregisterAudioTrackObserver(id: 7, observer: observer);
      expect(channel.unregistrations, hasLength(2));
      await engine.registerAudioTrackObserver(id: 8, observer: observer);
      expect(jsonDecode(channel.registrations.last.params), {'id': 8});
    });
  }

  test('release waits for registration and unregisters using the real id',
      () async {
    final registration =
        engine.registerAudioTrackObserver(id: 7, observer: observer);
    final released = engine.release();
    await Future.wait([registration, released]);
    expect(jsonDecode(channel.unregistrations.single.params), {'id': 7});
    expect(channel.handlers, isEmpty);
    expect(
        channel.clearedScopes, contains(const TypedScopedKey(MediaEngineImpl)));
    expect(channel.clearedScopes,
        contains(const TypedScopedKey(AudioTrackObserver)));
    await expectLater(
        engine.registerAudioTrackObserver(id: 8, observer: observer),
        throwsStateError);
  });
}
