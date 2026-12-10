import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine/src/binding/agora_rtc_engine_event_impl.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final screenErrors = {
    25: LocalVideoStreamError.localVideoStreamErrorScreenCaptureWindowHidden,
    26: LocalVideoStreamError
        .localVideoStreamErrorScreenCaptureWindowRecoverFromHidden,
    30: LocalVideoStreamError
        .localVideoStreamReasonScreenCaptureDisplayDisconnected,
  };
  for (final entry in screenErrors.entries) {
    test('screen capture error ${entry.key} reaches the public callback', () {
      LocalVideoStreamError? received;
      final wrapper = RtcEngineEventHandlerWrapper(RtcEngineEventHandler(
        onLocalVideoStateChanged: (source, state, error) {
          expect(source, VideoSourceType.videoSourceScreenPrimary);
          expect(state, LocalVideoStreamState.localVideoStreamStateCapturing);
          received = error;
        },
      ));
      expect(
        wrapper.handleEventInternal('onLocalVideoStateChanged',
            jsonEncode({'source': 2, 'state': 1, 'error': entry.key}), []),
        isTrue,
      );
      expect(received, entry.value);
    });
  }

  final permissions = {
    0: PermissionType.recordAudio,
    1: PermissionType.camera,
    2: PermissionType.screenCapture,
  };
  for (final entry in permissions.entries) {
    test('permission ${entry.key} is decoded and delivered once', () {
      final received = <PermissionType>[];
      final wrapper = RtcEngineEventHandlerWrapper(RtcEngineEventHandler(
        onPermissionGranted: received.add,
      ));
      expect(
        wrapper.handleEventInternal('onPermissionGranted',
            jsonEncode({'permissionType': entry.key}), []),
        isTrue,
      );
      expect(received, [entry.value]);
    });
  }

  test('an incomplete permission event does not invent a grant', () {
    final received = <PermissionType>[];
    final wrapper = RtcEngineEventHandlerWrapper(RtcEngineEventHandler(
      onPermissionGranted: received.add,
    ));
    expect(
        wrapper.handleEventInternal('onPermissionGranted', '{}', []), isTrue);
    expect(received, isEmpty);
  });
}
