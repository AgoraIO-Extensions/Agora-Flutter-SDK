import 'dart:convert';
import 'dart:typed_data';

import '/src/agora_base.dart';
import '/src/agora_media_base.dart';
import '/src/binding/agora_base_event_impl.dart';
import '/src/agora_rtc_engine_ext.dart';
import '/src/binding/agora_media_base_event_impl.dart';
import '/src/binding/agora_media_engine_impl.dart' as media_engine_impl_binding;
import 'package:iris_method_channel/iris_method_channel.dart';

// ignore_for_file: public_member_api_docs, unused_local_variable

class MediaEngineImpl extends media_engine_impl_binding.MediaEngineImpl
    with ScopedDisposableObjectMixin {
  MediaEngineImpl._(IrisMethodChannel irisMethodChannel)
      : super(irisMethodChannel);

  factory MediaEngineImpl.create(IrisMethodChannel irisMethodChannel) {
    return MediaEngineImpl._(irisMethodChannel);
  }

  final TypedScopedKey _mediaEngineScopedKey =
      const TypedScopedKey(MediaEngineImpl);

  final TypedScopedKey _audioTrackObserverScopedKey =
      const TypedScopedKey(AudioTrackObserver);
  final Set<AudioTrackObserver> _audioTrackObservers = {};
  int? _audioTrackObserverId;
  Future<void> _audioTrackObserverTail = Future<void>.value();
  bool _audioTrackObserversReleased = false;

  ScopedEvent _audioTrackObserverEvent(AudioTrackObserver observer) {
    return ScopedEvent(
        scopedKey: _audioTrackObserverScopedKey,
        registerName: 'MediaEngine_registerAudioTrackObserver_39ac049',
        unregisterName: 'MediaEngine_unregisterAudioTrackObserver_39ac049',
        handler: AudioTrackObserverWrapper(observer));
  }

  Future<void> _enqueueAudioTrackObserverOperation(
      Future<void> Function() operation) {
    if (_audioTrackObserversReleased) {
      return Future<void>.error(StateError('MediaEngine has been released'));
    }
    final next = _audioTrackObserverTail.then((_) => operation());
    // A failed operation must not prevent subsequent cleanup or retries.
    _audioTrackObserverTail = next.then<void>((_) {},
        onError: (Object error, StackTrace stackTrace) {});
    return next;
  }

  void _checkAudioTrackObserverResult(CallApiResult result) {
    if (result.irisReturnCode < 0) {
      throw AgoraRtcException(code: result.irisReturnCode);
    }
    final code = result.data['result'];
    if (code is int && code < 0) {
      throw AgoraRtcException(code: code);
    }
  }

  @override
  Future<void> registerAudioTrackObserver(
      {required int id, required AudioTrackObserver observer}) {
    return _enqueueAudioTrackObserverOperation(() async {
      // Iris currently owns one IAudioTrackObserver wrapper. A different id
      // must not silently reuse the method channel's cached native handler.
      if (_audioTrackObserverId != null && _audioTrackObserverId != id) {
        throw StateError('An audio track observer is already registered for '
            'track $_audioTrackObserverId');
      }
      if (_audioTrackObservers.contains(observer)) return;
      final event = _audioTrackObserverEvent(observer);
      final params = jsonEncode(createParams({'id': id}));
      final result =
          await irisMethodChannel.registerEventHandler(event, params);
      try {
        _checkAudioTrackObserverResult(result);
      } catch (_) {
        // The channel caches Dart handlers even when native registration fails.
        // Remove that cached handler so a retry reaches the native API again.
        await irisMethodChannel.unregisterEventHandler(event, params);
        await irisMethodChannel
            .unregisterEventHandlers(_audioTrackObserverScopedKey);
        rethrow;
      }
      _audioTrackObserverId = id;
      _audioTrackObservers.add(observer);
    });
  }

  Future<void> _removeAudioTrackObserver(
      int id, AudioTrackObserver observer) async {
    if (_audioTrackObserverId != id ||
        !_audioTrackObservers.contains(observer)) {
      return;
    }
    final result = await irisMethodChannel.unregisterEventHandler(
        _audioTrackObserverEvent(observer),
        jsonEncode(createParams({'id': id})));
    _checkAudioTrackObserverResult(result);
    _audioTrackObservers.remove(observer);
    if (_audioTrackObservers.isEmpty) _audioTrackObserverId = null;
  }

  @override
  Future<void> unregisterAudioTrackObserver(
      {required int id, required AudioTrackObserver observer}) {
    return _enqueueAudioTrackObserverOperation(
        () => _removeAudioTrackObserver(id, observer));
  }

  @override
  void registerAudioFrameObserver(AudioFrameObserver observer) async {
    final eventHandlerWrapper = AudioFrameObserverWrapper(observer);
    final param = createParams({});

    await irisMethodChannel.registerEventHandler(
        ScopedEvent(
            scopedKey: _mediaEngineScopedKey,
            registerName: 'MediaEngine_registerAudioFrameObserver_d873a64',
            unregisterName: 'MediaEngine_unregisterAudioFrameObserver',
            handler: eventHandlerWrapper),
        jsonEncode(param));
  }

  @override
  void registerVideoFrameObserver(VideoFrameObserver observer) async {
    final eventHandlerWrapper = VideoFrameObserverWrapper(observer);
    final param = createParams({});

    await irisMethodChannel.registerEventHandler(
        ScopedEvent(
            scopedKey: _mediaEngineScopedKey,
            registerName: 'MediaEngine_registerVideoFrameObserver_2cc0ef1',
            unregisterName: 'MediaEngine_unregisterVideoFrameObserver',
            handler: eventHandlerWrapper),
        jsonEncode(param));
  }

  @override
  void registerVideoEncodedFrameObserver(
      VideoEncodedFrameObserver observer) async {
    final eventHandlerWrapper = VideoEncodedFrameObserverWrapper(observer);
    final param = createParams({});

    await irisMethodChannel.registerEventHandler(
        ScopedEvent(
            scopedKey: _mediaEngineScopedKey,
            registerName:
                'MediaEngine_registerVideoEncodedFrameObserver_d45d579',
            unregisterName: 'MediaEngine_unregisterVideoEncodedFrameObserver',
            handler: eventHandlerWrapper),
        jsonEncode(param));
  }

  @override
  void unregisterAudioFrameObserver(AudioFrameObserver observer) async {
    final eventHandlerWrapper = AudioFrameObserverWrapper(observer);
    final param = createParams({});

    await irisMethodChannel.unregisterEventHandler(
        ScopedEvent(
            scopedKey: _mediaEngineScopedKey,
            registerName: 'MediaEngine_registerAudioFrameObserver_d873a64',
            unregisterName: 'MediaEngine_unregisterAudioFrameObserver',
            handler: eventHandlerWrapper),
        jsonEncode(param));
  }

  @override
  void unregisterVideoFrameObserver(VideoFrameObserver observer) async {
    final eventHandlerWrapper = VideoFrameObserverWrapper(observer);
    final param = createParams({});

    await irisMethodChannel.unregisterEventHandler(
        ScopedEvent(
            scopedKey: _mediaEngineScopedKey,
            registerName: 'MediaEngine_registerVideoFrameObserver_2cc0ef1',
            unregisterName: 'MediaEngine_unregisterVideoFrameObserver',
            handler: eventHandlerWrapper),
        jsonEncode(param));
  }

  @override
  void unregisterVideoEncodedFrameObserver(
      VideoEncodedFrameObserver observer) async {
    final eventHandlerWrapper = VideoEncodedFrameObserverWrapper(observer);
    final param = createParams({});
    await irisMethodChannel.unregisterEventHandler(
        ScopedEvent(
            scopedKey: _mediaEngineScopedKey,
            registerName:
                'MediaEngine_registerVideoEncodedFrameObserver_d45d579',
            unregisterName: 'MediaEngine_unregisterVideoEncodedFrameObserver',
            handler: eventHandlerWrapper),
        jsonEncode(param));
  }

  @override
  Future<void> pushVideoFrame(
      {required ExternalVideoFrame frame, int videoTrackId = 0}) async {
    const apiType = 'MediaEngine_pushVideoFrame_4e544e2';
    final json = frame.toJson();
    json['eglContext'] = 0;
    json['metadata_buffer'] = 0;
    final param = createParams({'frame': json, 'videoTrackId': videoTrackId});
    final List<Uint8List> buffers = [];
    // This is a little tricky that the buffers length must be 5
    buffers.add(frame.buffer ?? Uint8List.fromList([]));
    buffers.add(Uint8List.fromList([]));
    buffers.add(frame.metadataBuffer ?? Uint8List.fromList([]));
    buffers.add(frame.alphaBuffer ?? Uint8List.fromList([]));
    // This position should add the `d3d11_texture_2d`, but it's not suppoted on Flutter,
    // so add a empty placeholder here.
    buffers.add(Uint8List.fromList([]));
    final callApiResult = await irisMethodChannel.invokeMethod(
        IrisMethodCall(apiType, jsonEncode(param), buffers: buffers));

    if (callApiResult.irisReturnCode < 0) {
      throw AgoraRtcException(code: callApiResult.irisReturnCode);
    }
    final rm = callApiResult.data;
    final result = rm['result'];
    if (result < 0) {
      throw AgoraRtcException(code: result);
    }
  }

  @override
  Future<void> release() async {
    markDisposed();

    _audioTrackObserversReleased = true;
    await _audioTrackObserverTail;
    final id = _audioTrackObserverId;
    if (id != null) {
      // Generic scope cleanup sends an empty parameter string. Iris requires
      // the track id when unregistering this observer, including on release.
      for (final observer in _audioTrackObservers.toList()) {
        await _removeAudioTrackObserver(id, observer);
      }
    }
    await irisMethodChannel
        .unregisterEventHandlers(_audioTrackObserverScopedKey);
    await irisMethodChannel.unregisterEventHandlers(_mediaEngineScopedKey);
  }

  @override
  Future<void> dispose() async {
    await release();
  }

  @override
  void registerFaceInfoObserver(FaceInfoObserver observer) async {
    final eventHandlerWrapper = FaceInfoObserverWrapper(observer);
    final param = createParams({});

    await irisMethodChannel.registerEventHandler(
        ScopedEvent(
            scopedKey: _mediaEngineScopedKey,
            registerName: 'MediaEngine_registerFaceInfoObserver_0303ed6',
            unregisterName: 'MediaEngine_unregisterFaceInfoObserver',
            handler: eventHandlerWrapper),
        jsonEncode(param));
  }

  @override
  void unregisterFaceInfoObserver(FaceInfoObserver observer) async {
    final eventHandlerWrapper = FaceInfoObserverWrapper(observer);
    final param = createParams({});

    await irisMethodChannel.unregisterEventHandler(
        ScopedEvent(
            scopedKey: _mediaEngineScopedKey,
            registerName: 'MediaEngine_registerFaceInfoObserver_0303ed6',
            unregisterName: 'MediaEngine_unregisterFaceInfoObserver',
            handler: eventHandlerWrapper),
        jsonEncode(param));
  }
}
