import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/config/agora.config.dart' as config;
import 'package:agora_rtc_engine_example/components/example_actions_widget.dart';
import 'package:agora_rtc_engine_example/components/log_sink.dart';
import 'package:agora_rtc_engine_example/components/remote_video_views_widget.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

/// StreamMessage Example
///
/// Data stream messages (createDataStream / sendStreamMessage), plus the two
/// binary message channels added in 4.6: reliable data transmission (RDT,
/// sendRdtMessage) and media control messages (sendMediaControlMessage).
/// Both are off by default. This page turns them on with
/// `rtc.rdt_enable` / `rtc.rdt_auto_connect` / `rtc.media_control_message_enable`;
/// RDT needs the same parameters at the remote end, the remote user online and
/// the local user a broadcaster, and only works after
/// [RtcEngineEventHandler.onRdtStateChanged] reports [RdtState.rdtStateOpened].
class StreamMessage extends StatefulWidget {
  /// Construct the [StreamMessage]
  const StreamMessage({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _State();
}

class _State extends State<StreamMessage> with KeepRemoteVideoViewsMixin {
  late final RtcEngine _engine;
  bool _isReadyPreview = false;
  bool isJoined = false;
  late final TextEditingController _channelIdController;
  final TextEditingController _controller = TextEditingController();
  final TextEditingController _remoteUidController = TextEditingController();
  final TextEditingController _bytesController =
      TextEditingController(text: '41 00 ff e9');
  RdtStreamType _rdtStreamType = RdtStreamType.rdtStreamCmd;
  final Map<int, RdtState> _rdtState = {};

  @override
  void initState() {
    super.initState();
    _channelIdController = TextEditingController(text: config.channelId);
    _initEngine();
  }

  @override
  void dispose() {
    super.dispose();

    _dispose();
  }

  Future<void> _dispose() async {
    await _engine.release();
  }

  static const _binaryMessageParameters =
      '{"rtc.rdt_enable":true,"rtc.rdt_auto_connect":true,'
      '"rtc.media_control_message_enable":true}';

  Future<void> _initEngine() async {
    _engine = createAgoraRtcEngine();
    await _engine.initialize(RtcEngineContext(
      appId: config.appId,
      channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
      parameters: _binaryMessageParameters,
    ));
    // With joinChannel, RtcEngineContext.parameters alone does not open RDT
    // (NMS-32589), so set the parameters once more.
    await _engine.setParameters(_binaryMessageParameters);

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
      onLeaveChannel: (RtcConnection connection, RtcStats stats) {
        logSink.log(
            '[onLeaveChannel] connection: ${connection.toJson()} stats: ${stats.toJson()}');
        setState(() {
          isJoined = false;
        });
      },
      onStreamMessage: (RtcConnection connection, int remoteUid, int streamId,
          Uint8List data, int length, int sentTs) {
        logSink.log(
            '[onStreamMessage] connection: ${connection.toJson()} remoteUid: $remoteUid, streamId: $streamId, data: $data, length: $length, sentTs: $sentTs');
        _showMyDialog(remoteUid, streamId, utf8.decode(data));
      },
      onStreamMessageError: (RtcConnection connection, int remoteUid,
          int streamId, ErrorCodeType code, int missed, int cached) {
        logSink.log(
            '[onStreamMessageError] connection: ${connection.toJson()} remoteUid: $remoteUid, streamId: $streamId, code: $code, missed: $missed, cached: $cached');
      },
      onUserJoined: (RtcConnection connection, int remoteUid, int elapsed) {
        if (_remoteUidController.text.isEmpty) {
          _remoteUidController.text = '$remoteUid';
        }
      },
      onRdtStateChanged:
          (RtcConnection connection, int userId, RdtState state) {
        logSink.log('[onRdtStateChanged] userId: $userId state: $state');
        setState(() => _rdtState[userId] = state);
      },
      onRdtMessage: (RtcConnection connection, int userId, RdtStreamType type,
          Uint8List data, int length) {
        logSink.log('[onRdtMessage] userId: $userId type: $type '
            'data: ${_hex(data)} length: $length');
      },
      onMediaControlMessage:
          (RtcConnection connection, int userId, Uint8List data, int length) {
        logSink.log('[onMediaControlMessage] userId: $userId '
            'data: ${_hex(data)} length: $length');
      },
    ));

    // enable video module and set up video encoding configs
    await _engine.enableVideo();

    // make this room live broadcasting room
    await _engine.setClientRole(role: ClientRoleType.clientRoleBroadcaster);

    setState(() {
      _isReadyPreview = true;
    });
  }

  Future<void> _joinChannel() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      await [Permission.microphone, Permission.camera].request();
    }
    await _engine.joinChannel(
        token: config.token,
        channelId: _channelIdController.text,
        uid: config.uid,
        options: const ChannelMediaOptions());
  }

  Future<void> _leaveChannel() async {
    await _engine.leaveChannel();
    setState(_rdtState.clear);
  }

  static String _hex(Uint8List data) =>
      data.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');

  /// Parses hex bytes such as `41 00 ff e9`, so that 0x00 / 0xff payloads can
  /// be sent.
  Uint8List? _bytes() {
    final bytes = <int>[];
    for (final p in _bytesController.text.trim().split(RegExp(r'[\s,]+'))) {
      if (p.isEmpty) continue;
      final v = int.tryParse(p, radix: 16);
      if (v == null || v < 0 || v > 0xff) return null;
      bytes.add(v);
    }
    return bytes.isEmpty ? null : Uint8List.fromList(bytes);
  }

  Future<void> _sendBinary({required bool rdt}) async {
    final api = rdt ? 'sendRdtMessage' : 'sendMediaControlMessage';
    final uid = int.tryParse(_remoteUidController.text);
    final data = _bytes();
    if (uid == null || data == null) {
      logSink.log('[$api] invalid remote uid or hex bytes');
      return;
    }
    try {
      if (rdt) {
        await _engine.sendRdtMessage(
            uid: uid, type: _rdtStreamType, data: data, length: data.length);
      } else {
        await _engine.sendMediaControlMessage(
            uid: uid, data: data, length: data.length);
      }
      logSink.log('[$api] to $uid: ${_hex(data)}');
    } on AgoraRtcException catch (e) {
      logSink.log(
          '[$api] error: ${e.code} (RDT state of $uid: ${_rdtState[uid]})');
    }
  }

  Future<void> _showMyDialog(int uid, int streamId, String data) async {
    return showDialog(
      context: context,
      barrierDismissible: false, // user must tap button!
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Receive from uid:$uid'),
          content: SingleChildScrollView(
            child: ListBody(
              children: <Widget>[Text('StreamId $streamId:$data')],
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('Ok'),
              onPressed: () {
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  Future<void> _onPressSend() async {
    if (_controller.text.isEmpty) {
      return;
    }

    try {
      final streamId = await _engine.createDataStream(
          const DataStreamConfig(syncWithAudio: false, ordered: false));
      final data = Uint8List.fromList(utf8.encode(_controller.text));
      await _engine.sendStreamMessage(
          streamId: streamId, data: data, length: data.length);
      _controller.clear();
    } catch (e) {
      logSink.log('sendStreamMessage error: ${e.toString()}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ExampleActionsWidget(
      displayContentBuilder: (context, isLayoutHorizontal) {
        if (!_isReadyPreview) return Container();

        return Stack(
          children: [
            AgoraVideoView(
              controller: VideoViewController(
                  rtcEngine: _engine, canvas: const VideoCanvas(uid: 0)),
            ),
            Align(
              alignment: Alignment.topLeft,
              child: RemoteVideoViewsWidget(
                key: keepRemoteVideoViewsKey,
                rtcEngine: _engine,
                channelId: _channelIdController.text,
              ),
            )
          ],
        );
      },
      actionsBuilder: (context, isLayoutHorizontal) {
        return Column(
          mainAxisAlignment: MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _channelIdController,
              decoration: const InputDecoration(hintText: 'Channel ID'),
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
            if (isJoined)
              Row(
                mainAxisSize: MainAxisSize.max,
                children: [
                  Expanded(
                      child: TextField(
                          controller: _controller,
                          decoration: const InputDecoration(
                            hintText: 'Input Message',
                          ))),
                  ElevatedButton(
                    onPressed: _onPressSend,
                    child: const Text('Send'),
                  ),
                ],
              ),
            if (isJoined && !kIsWeb) ...[
              Text(
                  'RDT state: ${_rdtState.entries.map((e) => '${e.key}: ${e.value.name}').join(', ')}'),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _remoteUidController,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: 'Remote uid'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _bytesController,
                      decoration: const InputDecoration(labelText: 'Hex bytes'),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  DropdownButton<RdtStreamType>(
                    value: _rdtStreamType,
                    items: const [
                      DropdownMenuItem(
                          value: RdtStreamType.rdtStreamCmd,
                          child: Text('CMD')),
                      DropdownMenuItem(
                          value: RdtStreamType.rdtStreamData,
                          child: Text('DATA')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _rdtStreamType = v);
                    },
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () => _sendBinary(rdt: true),
                    child: const Text('sendRdtMessage'),
                  ),
                ],
              ),
              ElevatedButton(
                onPressed: () => _sendBinary(rdt: false),
                child: const Text('sendMediaControlMessage'),
              ),
            ],
          ],
        );
      },
    );
  }
}
