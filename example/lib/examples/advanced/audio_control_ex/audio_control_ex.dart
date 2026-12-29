import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/components/example_actions_widget.dart';
import 'package:agora_rtc_engine_example/components/log_sink.dart';
import 'package:agora_rtc_engine_example/config/agora.config.dart' as config;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

/// AudioControlEx Example
///
/// Audio controls of a voice-chat room that joins with [RtcEngineEx.joinChannelEx]
/// and that no other example page shows:
/// - [RtcEngineEx.muteAllRemoteAudioStreamsEx]
/// - broadcaster / audience switch with [RtcEngineEx.updateChannelMediaOptionsEx]
/// - [RtcEngineEx.enableAudioVolumeIndicationEx] on (200 ms) and off (interval 0)
/// - [RtcEngine.setAINSMode] (AI noise suppression)
/// - [RtcEngine.muteRecordingSignal]
/// - media player seek with `enable_seek_audio_callback`, which makes the
///   player report [MediaPlayerEvent.playerEventFirstFrameAfterSeek]
class AudioControlEx extends StatefulWidget {
  /// Construct the [AudioControlEx]
  const AudioControlEx({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() => _State();
}

class _State extends State<AudioControlEx> {
  late final RtcEngineEx _engine;
  bool _isReady = false;
  RtcConnection? _connection;
  final List<int> _remoteUids = [];
  late final TextEditingController _channelController;
  late final TextEditingController _uidController;
  late final TextEditingController _urlController;

  bool _muteAllRemote = false;
  bool _audience = false;
  bool _volumeIndication = false;
  String _volumeText = '';
  bool _ains = false;
  AudioAinsMode _ainsMode = AudioAinsMode.ainsModeBalanced;
  bool _recordingSignalMuted = false;

  MediaPlayer? _player;
  bool _playerOpened = false;
  int _lastSeekAtMs = 0;
  String _seekResult = '';

  @override
  void initState() {
    super.initState();
    _channelController = TextEditingController(text: config.channelId);
    // joinChannelEx needs a non-zero local uid (0 returns -121).
    _uidController = TextEditingController(text: '2001');
    _urlController = TextEditingController(
        text: 'https://download.agora.io/demo/test/Agora.io-Interactions.mp4');
    _initEngine();
  }

  @override
  void dispose() {
    super.dispose();
    _dispose();
  }

  Future<void> _dispose() async {
    final player = _player;
    if (player != null) {
      await player.stop();
      await _engine.destroyMediaPlayer(player);
    }
    final connection = _connection;
    if (connection != null) {
      await _engine.leaveChannelEx(connection: connection);
    }
    await _engine.release();
  }

  Future<void> _initEngine() async {
    _engine = createAgoraRtcEngineEx();
    await _engine.initialize(RtcEngineContext(
      appId: config.appId,
      channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
    ));
    _engine.registerEventHandler(RtcEngineEventHandler(
      onError: (ErrorCodeType err, String msg) {
        logSink.log('[onError] err: $err, msg: $msg');
      },
      onJoinChannelSuccess: (RtcConnection connection, int elapsed) {
        logSink.log(
            '[onJoinChannelSuccess] connection: ${connection.toJson()} elapsed: $elapsed');
        setState(() => _connection = connection);
      },
      onLeaveChannel: (RtcConnection connection, RtcStats stats) {
        logSink.log('[onLeaveChannel] connection: ${connection.toJson()}');
        setState(_resetChannelState);
      },
      onUserJoined: (RtcConnection connection, int remoteUid, int elapsed) {
        logSink.log('[onUserJoined] remoteUid: $remoteUid');
        setState(() => _remoteUids.add(remoteUid));
      },
      onUserOffline: (RtcConnection connection, int remoteUid,
          UserOfflineReasonType reason) {
        logSink.log('[onUserOffline] remoteUid: $remoteUid reason: $reason');
        setState(() => _remoteUids.remove(remoteUid));
      },
      onClientRoleChanged: (RtcConnection connection, ClientRoleType oldRole,
          ClientRoleType newRole, ClientRoleOptions newRoleOptions) {
        logSink.log('[onClientRoleChanged] $oldRole -> $newRole');
      },
      onRemoteAudioStateChanged: (RtcConnection connection, int remoteUid,
          RemoteAudioState state, RemoteAudioStateReason reason, int elapsed) {
        logSink.log(
            '[onRemoteAudioStateChanged] remoteUid: $remoteUid state: $state reason: $reason');
      },
      onAudioVolumeIndication: (RtcConnection connection,
          List<AudioVolumeInfo> speakers, int speakerNumber, int totalVolume) {
        setState(() {
          _volumeText = 'speakers: $speakerNumber, totalVolume: $totalVolume, '
              'at ${DateTime.now().toIso8601String().substring(11, 19)}';
        });
      },
    ));
    await _engine.enableAudio();
    setState(() => _isReady = true);
  }

  void _resetChannelState() {
    _connection = null;
    _remoteUids.clear();
    _muteAllRemote = false;
    _audience = false;
    _volumeIndication = false;
    _volumeText = '';
  }

  Future<void> _joinOrLeave() async {
    final connection = _connection;
    if (connection != null) {
      await _engine.leaveChannelEx(connection: connection);
      return;
    }
    if (!kIsWeb) {
      await Permission.microphone.request();
    }
    await _run(
        'joinChannelEx',
        () => _engine.joinChannelEx(
              token: config.token,
              connection: RtcConnection(
                  channelId: _channelController.text,
                  localUid: int.tryParse(_uidController.text) ?? 0),
              options: const ChannelMediaOptions(
                clientRoleType: ClientRoleType.clientRoleBroadcaster,
                publishMicrophoneTrack: true,
                autoSubscribeAudio: true,
              ),
            ));
  }

  /// Runs [action], logs the call and the error code if it throws.
  Future<bool> _run(String call, Future<void> Function() action) async {
    try {
      await action();
      logSink.log('[$call] ok');
      return true;
    } on AgoraRtcException catch (e) {
      logSink.log('[$call] error: ${e.code}');
      return false;
    }
  }

  Future<void> _toggleMuteAllRemote(bool mute) async {
    if (await _run(
        'muteAllRemoteAudioStreamsEx mute=$mute',
        () => _engine.muteAllRemoteAudioStreamsEx(
            mute: mute, connection: _connection!))) {
      setState(() => _muteAllRemote = mute);
    }
  }

  Future<void> _toggleAudience(bool audience) async {
    final role = audience
        ? ClientRoleType.clientRoleAudience
        : ClientRoleType.clientRoleBroadcaster;
    if (await _run(
        'updateChannelMediaOptionsEx clientRoleType=${role.name}',
        () => _engine.updateChannelMediaOptionsEx(
            options: ChannelMediaOptions(
                clientRoleType: role, publishMicrophoneTrack: !audience),
            connection: _connection!))) {
      setState(() => _audience = audience);
    }
  }

  Future<void> _toggleVolumeIndication(bool enable) async {
    final interval = enable ? 200 : 0;
    if (await _run(
        'enableAudioVolumeIndicationEx interval=$interval',
        () => _engine.enableAudioVolumeIndicationEx(
            interval: interval,
            smooth: 3,
            reportVad: true,
            connection: _connection!))) {
      setState(() {
        _volumeIndication = enable;
        if (!enable) _volumeText = '${_volumeText.split(' (')[0]} (stopped)';
      });
    }
  }

  Future<void> _toggleAins(bool enabled) async {
    if (await _run('setAINSMode enabled=$enabled mode=${_ainsMode.name}',
        () => _engine.setAINSMode(enabled: enabled, mode: _ainsMode))) {
      setState(() => _ains = enabled);
    }
  }

  Future<void> _toggleRecordingSignal(bool mute) async {
    if (await _run('muteRecordingSignal mute=$mute',
        () => _engine.muteRecordingSignal(mute))) {
      setState(() => _recordingSignalMuted = mute);
    }
  }

  Future<void> _openPlayer() async {
    var player = _player;
    if (player == null) {
      player = await _engine.createMediaPlayer();
      player!.registerPlayerSourceObserver(MediaPlayerSourceObserver(
        onPlayerSourceStateChanged:
            (MediaPlayerState state, MediaPlayerReason reason) {
          logSink.log('[onPlayerSourceStateChanged] $state $reason');
          if (state == MediaPlayerState.playerStateOpenCompleted) {
            setState(() => _playerOpened = true);
            _player?.play();
          }
        },
        onPlayerEvent:
            (MediaPlayerEvent eventCode, int elapsedTime, String message) {
          logSink.log('[onPlayerEvent] $eventCode elapsedTime: $elapsedTime');
          if (eventCode == MediaPlayerEvent.playerEventFirstFrameAfterSeek) {
            final cost = DateTime.now().millisecondsSinceEpoch - _lastSeekAtMs;
            setState(() =>
                _seekResult = 'playerEventFirstFrameAfterSeek after ${cost}ms');
          }
        },
      ));
      _player = player;
    }
    // playerEventFirstFrameAfterSeek is only reported when this option is on
    // (default 0).
    await _run(
        'setPlayerOptionInInt enable_seek_audio_callback=1',
        () => player!
            .setPlayerOptionInInt(key: 'enable_seek_audio_callback', value: 1));
    await _run(
        'open', () => player!.open(url: _urlController.text, startPos: 0));
  }

  Future<void> _seek() async {
    final player = _player!;
    final duration = await player.getDuration();
    final pos = await player.getPlayPosition();
    final target = (pos + 10000) < duration ? pos + 10000 : 0;
    setState(() => _seekResult = 'waiting for playerEventFirstFrameAfterSeek');
    _lastSeekAtMs = DateTime.now().millisecondsSinceEpoch;
    await _run('seek $target', () => player.seek(target));
  }

  Future<void> _closePlayer() async {
    final player = _player;
    if (player == null) return;
    await _run('stop', () => player.stop());
    setState(() {
      _playerOpened = false;
      _seekResult = '';
    });
  }

  Widget _switch(String label, bool value, ValueChanged<bool>? onChanged) {
    return Row(
      children: [
        Expanded(child: Text(label)),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final joined = _connection != null;
    return ExampleActionsWidget(
      displayContentBuilder: (context, isLayoutHorizontal) {
        if (!_isReady) return Container();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Joined: ${_connection?.toJson() ?? '-'}'),
            Text('Remote users: ${_remoteUids.join(', ')}'),
            Text('Volume indication: $_volumeText'),
            Text('Seek: $_seekResult'),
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
              enabled: !joined,
              decoration: const InputDecoration(labelText: 'Channel ID'),
            ),
            TextField(
              controller: _uidController,
              enabled: !joined,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Local uid'),
            ),
            ElevatedButton(
              onPressed: _isReady ? _joinOrLeave : null,
              child: Text(joined ? 'leaveChannelEx' : 'joinChannelEx'),
            ),
            _switch('muteAllRemoteAudioStreamsEx', _muteAllRemote,
                joined ? _toggleMuteAllRemote : null),
            _switch('Audience (updateChannelMediaOptionsEx)', _audience,
                joined ? _toggleAudience : null),
            _switch('enableAudioVolumeIndicationEx (200 ms / 0)',
                _volumeIndication, joined ? _toggleVolumeIndication : null),
            _switch('muteRecordingSignal', _recordingSignalMuted,
                joined ? _toggleRecordingSignal : null),
            _switch('setAINSMode', _ains, _isReady ? _toggleAins : null),
            DropdownButton<AudioAinsMode>(
              value: _ainsMode,
              items: AudioAinsMode.values
                  .map((e) => DropdownMenuItem(value: e, child: Text(e.name)))
                  .toList(),
              onChanged: _ains
                  ? null
                  : (v) {
                      if (v != null) setState(() => _ainsMode = v);
                    },
            ),
            const Divider(),
            TextField(
              controller: _urlController,
              decoration: const InputDecoration(labelText: 'Media player URL'),
            ),
            Row(
              children: [
                ElevatedButton(
                  onPressed: _isReady && !_playerOpened ? _openPlayer : null,
                  child: const Text('Open'),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _playerOpened ? _seek : null,
                  child: const Text('Seek +10 s'),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _playerOpened ? _closePlayer : null,
                  child: const Text('Stop'),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
