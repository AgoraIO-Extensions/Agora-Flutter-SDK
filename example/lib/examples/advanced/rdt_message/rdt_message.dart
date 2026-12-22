import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/components/example_actions_widget.dart';
import 'package:agora_rtc_engine_example/components/log_sink.dart';
import 'package:agora_rtc_engine_example/config/agora.config.dart' as config;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// RDT / media control binary message test page (CSD-81104).
///
/// Payload format (same as the macOS Native sender used in the case):
///   bytes 0..9 = A5, case id, uint32 LE total length, 00 80 FF C3
///   byte i (i >= 10) = (i * 31 + 7 + case_id * 13) & 0xff
/// Every received payload is checked byte by byte. Each result is also
/// printed with the prefix "[CSD-81104]" (logcat / iOS syslog).
class RdtMessage extends StatefulWidget {
  /// Construct the [RdtMessage]
  const RdtMessage({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _State();
}

/// Build test payload [caseId] of [length] bytes.
Uint8List buildRdtPayload(int caseId, int length) {
  final b = Uint8List(length);
  for (var i = 10; i < length; i++) {
    b[i] = (i * 31 + 7 + caseId * 13) & 0xff;
  }
  final head = [
    0xA5,
    caseId,
    length & 0xff,
    (length >> 8) & 0xff,
    (length >> 16) & 0xff,
    (length >> 24) & 0xff,
    0x00,
    0x80,
    0xFF,
    0xC3
  ];
  for (var i = 0; i < head.length && i < length; i++) {
    b[i] = head[i];
  }
  return b;
}

/// Return the index of the first wrong byte, or -1 when [data] is a valid
/// test payload. Returns -2 when the header is not a test payload.
int checkRdtPayload(Uint8List data) {
  if (data.length < 10 || data[0] != 0xA5) return -2;
  final caseId = data[1];
  final expected = buildRdtPayload(caseId, data.length);
  final len = data[2] | data[3] << 8 | data[4] << 16 | data[5] << 24;
  if (len != data.length) return 2;
  for (var i = 0; i < data.length; i++) {
    if (data[i] != expected[i]) return i;
  }
  return -1;
}

String _hex(Uint8List b, [int n = 10]) => b
    .take(n)
    .map((e) => e.toRadixString(16).padLeft(2, '0').toUpperCase())
    .join();

class _State extends State<RdtMessage> {
  late final RtcEngine _engine;
  bool _ready = false;
  bool _isJoined = false;
  final Set<int> _openedPeers = {};
  late final TextEditingController _channelIdController;
  final TextEditingController _uidController = TextEditingController();
  final TextEditingController _localUidController =
      TextEditingController(text: '222');
  final TextEditingController _textController =
      TextEditingController(text: '你好，RDT\u0000abc');
  final List<String> _results = [];

  @override
  void initState() {
    super.initState();
    _channelIdController = TextEditingController(text: config.channelId);
    _initEngine();
  }

  @override
  void dispose() {
    super.dispose();
    _engine.release();
  }

  static const _mediaControlParam = '{"rtc.media_control_message_enable":true}';

  void _log(String msg) {
    // ignore: avoid_print
    print('[CSD-81104] $msg');
    logSink.log(msg);
    if (!mounted) return;
    setState(() {
      _results.insert(0, msg);
      if (_results.length > 50) _results.removeLast();
    });
  }

  void _onReceived(String api, int userId, Uint8List data, int length) {
    final bad = checkRdtPayload(data);
    final verdict = bad == -1
        ? 'valid=true'
        : bad == -2
            ? 'text=${utf8.decode(data, allowMalformed: true)}'
            : 'valid=false firstBad=$bad';
    _log('[$api] from=$userId length=$length received=${data.length} '
        'head=${_hex(data)} $verdict');
  }

  Future<void> _initEngine() async {
    _engine = createAgoraRtcEngine();
    await _engine.initialize(RtcEngineContext(appId: config.appId));
    _engine.registerEventHandler(RtcEngineEventHandler(
      onError: (err, msg) => _log('[onError] $err $msg'),
      onJoinChannelSuccess: (connection, elapsed) {
        _log('[onJoinChannelSuccess] ${connection.channelId} '
            'uid=${connection.localUid}');
        // MediaControl is off by default; Native returns -5 (ERR_REFUSED) when sending
        // without it. The switch is per connection, so set it again after joining.
        _engine.setParameters(_mediaControlParam);
        setState(() => _isJoined = true);
      },
      onLeaveChannel: (connection, stats) {
        setState(() {
          _isJoined = false;
          _openedPeers.clear();
        });
      },
      onUserJoined: (connection, remoteUid, elapsed) =>
          _log('[onUserJoined] $remoteUid'),
      onUserOffline: (connection, remoteUid, reason) {
        _log('[onUserOffline] $remoteUid');
        setState(() => _openedPeers.remove(remoteUid));
      },
      onRdtStateChanged: (connection, userId, state) {
        _log('[onRdtStateChanged] uid=$userId state=$state');
        setState(() {
          if (state == RdtState.rdtStateOpened) {
            _openedPeers.add(userId);
            if (_uidController.text.isEmpty) {
              _uidController.text = '$userId';
            }
          } else {
            _openedPeers.remove(userId);
          }
        });
      },
      onRdtMessage: (connection, userId, type, data, length) => _onReceived(
          'onRdtMessage type=${type.value()}', userId, data, length),
      onMediaControlMessage: (connection, userId, data, length) =>
          _onReceived('onMediaControlMessage', userId, data, length),
    ));
    // RDT has to be enabled before joining the channel.
    await _engine.setParameters('{"rtc.rdt_auto_connect":true}');
    await _engine.setParameters('{"rtc.rdt_enable":true}');
    await _engine.setParameters(_mediaControlParam);
    _log('sdk ${(await _engine.getVersion()).version}');
    setState(() => _ready = true);
  }

  Future<void> _join() async {
    await _engine.joinChannel(
      token: config.token,
      channelId: _channelIdController.text,
      uid: int.tryParse(_localUidController.text) ?? 0,
      options: const ChannelMediaOptions(
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
        channelProfile: ChannelProfileType.channelProfileCommunication,
        publishCameraTrack: false,
        publishMicrophoneTrack: false,
        autoSubscribeAudio: false,
        autoSubscribeVideo: false,
      ),
    );
  }

  int? get _peer => int.tryParse(_uidController.text);

  Future<void> _send(String name, Future<void> Function(int uid) send) async {
    final uid = _peer;
    if (uid == null) {
      _log('$name: no peer uid (wait for RDT opened or type a uid)');
      return;
    }
    try {
      await send(uid);
      _log('$name -> $uid ret=0');
    } on AgoraRtcException catch (e) {
      _log('$name -> $uid error code=${e.code} ${e.message}');
    }
  }

  Future<void> _sendBinaryCases() async {
    const sizes = [32, 4096, 65536];
    for (var i = 0; i < sizes.length; i++) {
      final data = buildRdtPayload(i, sizes[i]);
      await _send(
          'sendRdtMessage case=$i length=${data.length}',
          (uid) => _engine.sendRdtMessage(
              uid: uid,
              type: RdtStreamType.rdtStreamData,
              data: data,
              length: data.length));
      await Future.delayed(const Duration(seconds: 1));
    }
  }

  Future<void> _sendText() async {
    final data = Uint8List.fromList(utf8.encode(_textController.text));
    await _send(
        'sendRdtMessage text length=${data.length} head=${_hex(data)}',
        (uid) => _engine.sendRdtMessage(
            uid: uid,
            type: RdtStreamType.rdtStreamData,
            data: data,
            length: data.length));
  }

  Future<void> _sendMediaControl() async {
    final data = buildRdtPayload(3, 1024);
    await _send(
        'sendMediaControlMessage case=3 length=${data.length}',
        (uid) => _engine.sendMediaControlMessage(
            uid: uid, data: data, length: data.length));
  }

  @override
  Widget build(BuildContext context) {
    return ExampleActionsWidget(
      displayContentBuilder: (context, isLayoutHorizontal) {
        return ListView(
          children: _results
              .map((e) => Text(e,
                  style: TextStyle(
                      fontSize: 12,
                      color: e.contains('valid=false')
                          ? Colors.red
                          : e.contains('valid=true')
                              ? Colors.green
                              : null)))
              .toList(),
        );
      },
      actionsBuilder: (context, isLayoutHorizontal) {
        if (!_ready) return Container();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _channelIdController,
              decoration: const InputDecoration(hintText: 'Channel ID'),
            ),
            TextField(
              controller: _localUidController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Local uid'),
            ),
            ElevatedButton(
              onPressed: _isJoined ? _engine.leaveChannel : _join,
              child: Text('${_isJoined ? 'Leave' : 'Join'} channel'),
            ),
            if (_isJoined) ...[
              Text('RDT opened with: ${_openedPeers.join(', ')}'),
              TextField(
                controller: _uidController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(hintText: 'Peer uid'),
              ),
              ElevatedButton(
                onPressed: _sendBinaryCases,
                child: const Text('Send binary 32 B / 4 KB / 64 KB'),
              ),
              ElevatedButton(
                onPressed: _sendMediaControl,
                child: const Text('Send media control 1 KB'),
              ),
              TextField(controller: _textController),
              ElevatedButton(
                onPressed: _sendText,
                child: const Text('Send text as UTF-8'),
              ),
            ],
          ],
        );
      },
    );
  }
}
