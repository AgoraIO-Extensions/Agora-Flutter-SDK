import 'dart:convert';
import 'dart:typed_data';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/config/agora.config.dart' as config;
import 'package:agora_rtc_engine_example/components/example_actions_widget.dart';
import 'package:agora_rtc_engine_example/components/log_sink.dart';
import 'package:flutter/material.dart';

/// RdtMessage Example
///
/// Sends reliable data transmission (RDT) and media control messages to a
/// remote user as raw bytes. Both are off by default: media control messages
/// need `rtc.media_control_message_enable`, and the SDK only opens an RDT
/// session when `rtc.rdt_enable` is on at both ends (`rtc.rdt_auto_connect`
/// makes it start the handshake), the remote user is online and the
/// local user is a broadcaster; until [RtcEngineEventHandler.onRdtStateChanged]
/// reports [RdtState.rdtStateOpened], `sendRdtMessage` fails.
class RdtMessage extends StatefulWidget {
  /// Construct the [RdtMessage]
  const RdtMessage({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _State();
}

class _State extends State<RdtMessage> {
  late final RtcEngine _engine;
  bool _isReady = false;
  bool isJoined = false;
  final Map<int, RdtState> _rdtState = {};
  late final TextEditingController _channelController;
  late final TextEditingController _uidController;
  late final TextEditingController _messageController;
  bool _hexInput = false;
  RdtStreamType _streamType = RdtStreamType.rdtStreamCmd;
  final List<String> _received = [];

  @override
  void initState() {
    super.initState();
    _channelController = TextEditingController(text: config.channelId);
    _uidController = TextEditingController();
    _messageController = TextEditingController(text: '41 00 ff e9');
    _hexInput = true;
    _initEngine();
  }

  @override
  void dispose() {
    super.dispose();
    _dispose();
  }

  Future<void> _dispose() async {
    await _engine.leaveChannel();
    await _engine.release();
  }

  Future<void> _initEngine() async {
    _engine = createAgoraRtcEngine();
    // RDT is off by default; turn it on while initializing.
    await _engine.initialize(RtcEngineContext(
      appId: config.appId,
      channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
      parameters: '{"rtc.rdt_enable":true,"rtc.rdt_auto_connect":true,'
          '"rtc.media_control_message_enable":true}',
    ));

    // Observed on OHOS (Native 4.6.70.3): with joinChannel, the RDT
    // parameters in RtcEngineContext.parameters did not open an RDT session
    // (with joinChannelEx they did), so set them once more.
    await _engine.setParameters(
        '{"rtc.rdt_enable":true,"rtc.rdt_auto_connect":true,'
        '"rtc.media_control_message_enable":true}');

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
        logSink.log('[onUserJoined] remoteUid: $rUid');
        if (_uidController.text.isEmpty) {
          _uidController.text = '$rUid';
        }
      },
      onUserOffline:
          (RtcConnection connection, int rUid, UserOfflineReasonType reason) {
        logSink.log('[onUserOffline] remoteUid: $rUid reason: $reason');
        setState(() {
          _rdtState.remove(rUid);
        });
      },
      onLeaveChannel: (RtcConnection connection, RtcStats stats) {
        logSink.log('[onLeaveChannel]');
        setState(() {
          isJoined = false;
          _rdtState.clear();
        });
      },
      onRdtStateChanged:
          (RtcConnection connection, int userId, RdtState state) {
        logSink.log('[onRdtStateChanged] userId: $userId state: $state');
        setState(() {
          _rdtState[userId] = state;
        });
      },
      onRdtMessage: (RtcConnection connection, int userId, RdtStreamType type,
          Uint8List data, int length) {
        final line = 'RDT ${type.name} from $userId: ${_hex(data)} '
            '(length: $length)';
        logSink.log('[onRdtMessage] $line');
        setState(() {
          _received.insert(0, line);
        });
      },
      onMediaControlMessage:
          (RtcConnection connection, int userId, Uint8List data, int length) {
        final line = 'Media control from $userId: ${_hex(data)} '
            '(length: $length)';
        logSink.log('[onMediaControlMessage] $line');
        setState(() {
          _received.insert(0, line);
        });
      },
    ));

    await _engine.enableAudio();
    await _engine.setClientRole(role: ClientRoleType.clientRoleBroadcaster);

    setState(() {
      _isReady = true;
    });
  }

  Future<void> _joinChannel() async {
    await _engine.joinChannel(
      token: config.token,
      channelId: _channelController.text,
      uid: config.uid,
      options: const ChannelMediaOptions(
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
      ),
    );
  }

  Future<void> _leaveChannel() async {
    await _engine.leaveChannel();
  }

  static String _hex(Uint8List data) =>
      data.map((b) => b.toRadixString(16).padLeft(2, '0')).join(' ');

  /// The message box holds either text (sent as UTF-8) or hex bytes such as
  /// `41 00 ff e9`, so that 0x00 / 0xff payloads can be tested.
  Uint8List? _payload() {
    final text = _messageController.text;
    if (!_hexInput) return Uint8List.fromList(utf8.encode(text));
    final parts = text.trim().split(RegExp(r'[\s,]+'));
    final bytes = <int>[];
    for (final p in parts) {
      if (p.isEmpty) continue;
      final v = int.tryParse(p, radix: 16);
      if (v == null || v < 0 || v > 0xff) return null;
      bytes.add(v);
    }
    return Uint8List.fromList(bytes);
  }

  int? _targetUid() => int.tryParse(_uidController.text);

  Future<void> _sendRdt() async {
    final uid = _targetUid();
    final data = _payload();
    if (uid == null || data == null) {
      logSink.log('[sendRdtMessage] invalid uid or payload');
      return;
    }
    try {
      await _engine.sendRdtMessage(
          uid: uid, type: _streamType, data: data, length: data.length);
      logSink
          .log('[sendRdtMessage] to $uid ${_streamType.name}: ${_hex(data)}');
    } on AgoraRtcException catch (e) {
      logSink.log('[sendRdtMessage] error: ${e.code} '
          '(RDT state of $uid: ${_rdtState[uid]})');
    }
  }

  Future<void> _sendMediaControl() async {
    final uid = _targetUid();
    final data = _payload();
    if (uid == null || data == null) {
      logSink.log('[sendMediaControlMessage] invalid uid or payload');
      return;
    }
    try {
      await _engine.sendMediaControlMessage(
          uid: uid, data: data, length: data.length);
      logSink.log('[sendMediaControlMessage] to $uid: ${_hex(data)}');
    } on AgoraRtcException catch (e) {
      logSink.log('[sendMediaControlMessage] error: ${e.code}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ExampleActionsWidget(
      displayContentBuilder: (context, isLayoutHorizontal) {
        if (!_isReady) return Container();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('RDT state: ${_rdtState.entries.map((e) => '${e.key}: '
                '${e.value.name}').join(', ')}'),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: _received
                    .map((e) => Text(e, style: const TextStyle(fontSize: 12)))
                    .toList(),
              ),
            ),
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
              controller: _channelController,
              decoration: const InputDecoration(hintText: 'Channel ID'),
            ),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: isJoined ? _leaveChannel : _joinChannel,
                    child: Text('${isJoined ? 'Leave' : 'Join'} channel'),
                  ),
                ),
              ],
            ),
            TextField(
              controller: _uidController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Remote uid'),
            ),
            TextField(
              controller: _messageController,
              decoration: InputDecoration(
                  labelText: _hexInput ? 'Hex bytes' : 'Text (UTF-8)'),
            ),
            Row(
              children: [
                const Text('Hex'),
                Switch(
                  value: _hexInput,
                  onChanged: (v) => setState(() => _hexInput = v),
                ),
                DropdownButton<RdtStreamType>(
                  value: _streamType,
                  items: const [
                    DropdownMenuItem(
                        value: RdtStreamType.rdtStreamCmd, child: Text('CMD')),
                    DropdownMenuItem(
                        value: RdtStreamType.rdtStreamData,
                        child: Text('DATA')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _streamType = v);
                  },
                ),
              ],
            ),
            ElevatedButton(
              onPressed: isJoined ? _sendRdt : null,
              child: const Text('sendRdtMessage'),
            ),
            ElevatedButton(
              onPressed: isJoined ? _sendMediaControl : null,
              child: const Text('sendMediaControlMessage'),
            ),
          ],
        );
      },
    );
  }
}
