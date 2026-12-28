import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/config/agora.config.dart' as config;
import 'package:agora_rtc_engine_example/components/example_actions_widget.dart';
import 'package:agora_rtc_engine_example/components/log_sink.dart';
import 'package:flutter/material.dart';

/// PushAudioFrame Example
///
/// - Custom audio track: [MediaEngine.pushAudioFrame] with a generated tone,
///   published through [ChannelMediaOptions.publishCustomAudioTrack].
/// - External AEC: [RtcEngine.enableEchoCancellationExternal], then
///   [MediaEngine.pushCaptureAudioFrame] (near-end) and
///   [MediaEngine.pushReverseAudioFrame] (far-end reference).
class PushAudioFrame extends StatefulWidget {
  /// Construct the [PushAudioFrame]
  const PushAudioFrame({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _State();
}

const int _sampleRate = 48000;
const int _channels = 1;
const int _frameMs = 20;
const int _samplesPerChannel = _sampleRate * _frameMs ~/ 1000;

class _State extends State<PushAudioFrame> {
  late final RtcEngine _engine;
  bool _isReadyPreview = false;

  bool isJoined = false;
  Set<int> remoteUid = {};
  late TextEditingController _controller;
  late TextEditingController _aecDelayController;

  int _customTrackId = -1;
  bool _publishCustomAudioTrackAec = false;
  bool _externalAec = false;

  Timer? _trackTimer;
  int _trackPushed = 0;
  Timer? _aecTimer;
  int _capturePushed = 0;
  int _reversePushed = 0;
  String _lastError = '';
  double _phase = 0;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: config.channelId);
    _aecDelayController = TextEditingController(text: '0');

    _initEngine();
  }

  @override
  void dispose() {
    super.dispose();
    _dispose();
  }

  Future<void> _dispose() async {
    _trackTimer?.cancel();
    _aecTimer?.cancel();
    if (_customTrackId >= 0) {
      await _engine.getMediaEngine().destroyCustomAudioTrack(_customTrackId);
    }
    await _engine.leaveChannel();
    await _engine.release();
  }

  Future<void> _initEngine() async {
    _engine = createAgoraRtcEngine();
    await _engine.initialize(RtcEngineContext(
      appId: config.appId,
    ));

    _engine.registerEventHandler(RtcEngineEventHandler(
      onError: (ErrorCodeType err, String msg) {
        logSink.log('[onError] err: $err, msg: $msg');
      },
      onJoinChannelSuccess: (RtcConnection connection, int elapsed) {
        logSink.log(
            '[onJoinChannelSuccess] connection: ${connection.toJson()} elapsed: $elapsed');
        setState(() {
          isJoined = true;
        });
      },
      onUserJoined: (RtcConnection connection, int rUid, int elapsed) {
        logSink.log(
            '[onUserJoined] connection: ${connection.toJson()} remoteUid: $rUid elapsed: $elapsed');
        setState(() {
          remoteUid.add(rUid);
        });
      },
      onUserOffline:
          (RtcConnection connection, int rUid, UserOfflineReasonType reason) {
        logSink.log(
            '[onUserOffline] connection: ${connection.toJson()}  rUid: $rUid reason: $reason');
        setState(() {
          remoteUid.removeWhere((element) => element == rUid);
        });
      },
      onLeaveChannel: (RtcConnection connection, RtcStats stats) {
        logSink.log(
            '[onLeaveChannel] connection: ${connection.toJson()} stats: ${stats.toJson()}');
        setState(() {
          isJoined = false;
          remoteUid.clear();
        });
      },
    ));

    await _engine.enableAudio();
    await _engine.setClientRole(role: ClientRoleType.clientRoleBroadcaster);

    _customTrackId = await _engine.getMediaEngine().createCustomAudioTrack(
        trackType: AudioTrackType.audioTrackMixable,
        config: const AudioTrackConfig(enableLocalPlayback: false));
    logSink.log('[createCustomAudioTrack] trackId: $_customTrackId');

    setState(() {
      _isReadyPreview = true;
    });
  }

  Future<void> _joinChannel() async {
    final options = ChannelMediaOptions(
      channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
      clientRoleType: ClientRoleType.clientRoleBroadcaster,
      publishMicrophoneTrack: true,
      publishCustomAudioTrack: true,
      publishCustomAudioTrackId: _customTrackId,
      publishCustomAudioTrackAec: _publishCustomAudioTrackAec,
    );
    if (_publishCustomAudioTrackAec && !_externalAec) {
      // The SDK rejects publishCustomAudioTrackAec (-2) unless external AEC
      // is on; turn on enableEchoCancellationExternal first.
      logSink.log('[joinChannel] publishCustomAudioTrackAec needs '
          'enableEchoCancellationExternal(true) first');
    }
    logSink.log('[joinChannel] options: ${options.toJson()}');
    await _engine.joinChannel(
      token: config.token,
      channelId: _controller.text,
      uid: config.uid,
      options: options,
    );
  }

  Future<void> _leaveChannel() async {
    _stopTrackPush();
    _stopAecPush();
    await _engine.leaveChannel();
  }

  /// One [_frameMs] ms frame of a 440 Hz tone, 16-bit PCM, mono.
  AudioFrame _toneFrame() {
    final data = ByteData(_samplesPerChannel * _channels * 2);
    for (int i = 0; i < _samplesPerChannel; i++) {
      final v = (math.sin(_phase) * 3000).round();
      data.setInt16(i * 2, v, Endian.little);
      _phase += 2 * math.pi * 440 / _sampleRate;
    }
    return AudioFrame(
      type: AudioFrameType.frameTypePcm16,
      samplesPerChannel: _samplesPerChannel,
      bytesPerSample: BytesPerSample.twoBytesPerSample,
      channels: _channels,
      samplesPerSec: _sampleRate,
      buffer: data.buffer.asUint8List(),
      renderTimeMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _logFirstError(String api, Object e) {
    final msg = '[$api] error: $e';
    if (msg != _lastError) {
      logSink.log(msg);
      setState(() {
        _lastError = msg;
      });
    }
  }

  // ---- Custom audio track ----

  void _startTrackPush() {
    _trackTimer?.cancel();
    _trackPushed = 0;
    _trackTimer =
        Timer.periodic(const Duration(milliseconds: _frameMs), (_) async {
      try {
        await _engine
            .getMediaEngine()
            .pushAudioFrame(frame: _toneFrame(), trackId: _customTrackId);
        _trackPushed++;
        if (_trackPushed % 50 == 0) setState(() {});
      } catch (e) {
        _logFirstError('pushAudioFrame', e);
      }
    });
    logSink.log('[pushAudioFrame] started, trackId: $_customTrackId');
    setState(() {});
  }

  void _stopTrackPush() {
    _trackTimer?.cancel();
    _trackTimer = null;
    setState(() {});
  }

  // ---- External AEC ----

  Future<void> _toggleExternalAec(bool enabled) async {
    final delay = int.tryParse(_aecDelayController.text) ?? 0;
    try {
      await _engine.enableEchoCancellationExternal(
          enabled: enabled, audioSourceDelay: delay);
      logSink.log(
          '[enableEchoCancellationExternal] enabled: $enabled audioSourceDelay: $delay');
      setState(() {
        _externalAec = enabled;
      });
    } catch (e) {
      logSink.log('[enableEchoCancellationExternal] error: $e');
    }
    if (!enabled) _stopAecPush();
  }

  void _startAecPush() {
    _aecTimer?.cancel();
    _capturePushed = 0;
    _reversePushed = 0;
    _aecTimer =
        Timer.periodic(const Duration(milliseconds: _frameMs), (_) async {
      final mediaEngine = _engine.getMediaEngine();
      try {
        await mediaEngine.pushReverseAudioFrame(_toneFrame());
        _reversePushed++;
      } catch (e) {
        _logFirstError('pushReverseAudioFrame', e);
      }
      try {
        await mediaEngine.pushCaptureAudioFrame(_toneFrame());
        _capturePushed++;
      } catch (e) {
        _logFirstError('pushCaptureAudioFrame', e);
      }
      if (_capturePushed % 50 == 0) setState(() {});
    });
    logSink.log('[pushCaptureAudioFrame / pushReverseAudioFrame] started');
    setState(() {});
  }

  void _stopAecPush() {
    _aecTimer?.cancel();
    _aecTimer = null;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ExampleActionsWidget(
      displayContentBuilder: (context, isLayoutHorizontal) {
        if (!_isReadyPreview) return Container();
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('custom track $_customTrackId: pushed $_trackPushed frames'),
              Text('pushCaptureAudioFrame: $_capturePushed frames'),
              Text('pushReverseAudioFrame: $_reversePushed frames'),
              if (_lastError.isNotEmpty)
                Text(_lastError, style: const TextStyle(color: Colors.red)),
            ],
          ),
        );
      },
      actionsBuilder: (context, isLayoutHorizontal) {
        return Column(
          mainAxisAlignment: MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _controller,
              decoration: const InputDecoration(hintText: 'Channel ID'),
            ),
            Row(
              children: [
                const Text('publishCustomAudioTrackAec'),
                Switch(
                  value: _publishCustomAudioTrackAec,
                  onChanged: isJoined
                      ? null
                      : (v) => setState(() {
                            _publishCustomAudioTrackAec = v;
                          }),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  flex: 1,
                  child: ElevatedButton(
                    onPressed: isJoined ? _leaveChannel : _joinChannel,
                    child: Text('${isJoined ? 'Leave' : 'Join'} channel'),
                  ),
                )
              ],
            ),
            const SizedBox(height: 10),
            const Text('Custom audio track',
                style: TextStyle(fontWeight: FontWeight.bold)),
            ElevatedButton(
              onPressed: _trackTimer == null ? _startTrackPush : _stopTrackPush,
              child: Text(_trackTimer == null
                  ? 'Start pushAudioFrame (440 Hz)'
                  : 'Stop pushAudioFrame'),
            ),
            const SizedBox(height: 10),
            const Text('External AEC',
                style: TextStyle(fontWeight: FontWeight.bold)),
            Row(
              children: [
                const Text('enableEchoCancellationExternal'),
                Switch(value: _externalAec, onChanged: _toggleExternalAec),
              ],
            ),
            TextField(
              controller: _aecDelayController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'audioSourceDelay'),
            ),
            ElevatedButton(
              onPressed: _aecTimer == null ? _startAecPush : _stopAecPush,
              child: Text(_aecTimer == null
                  ? 'Start pushCapture / pushReverse'
                  : 'Stop pushCapture / pushReverse'),
            ),
          ],
        );
      },
    );
  }
}
