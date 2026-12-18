import 'dart:async';
import 'dart:io';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/components/log_sink.dart';
import 'package:agora_rtc_engine_example/config/agora.config.dart' as config;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Exercises private LocalOnly access points and the real connection callbacks.
class LocalAccessPoint extends StatefulWidget {
  const LocalAccessPoint({Key? key, this.engineFactory}) : super(key: key);

  /// Override in widget tests to avoid starting a native engine.
  final RtcEngine Function()? engineFactory;

  @override
  State<LocalAccessPoint> createState() => _LocalAccessPointState();
}

class _LocalAccessPointState extends State<LocalAccessPoint> {
  final _formKey = GlobalKey<FormState>();
  final _appId = TextEditingController(text: config.appId);
  final _token = TextEditingController(text: config.token);
  final _channel = TextEditingController(text: config.channelId);
  final _uid = TextEditingController(text: '1');
  final _aps = TextEditingController();
  final List<String> _events = [];
  RtcEngine? _engine;
  RtcEngineEventHandler? _handler;
  Future<void> _pending = Future<void>.value();
  Timer? _timer;
  DateTime? _connectedSince;
  bool _busy = false;
  bool _closing = false;
  bool _joinSucceeded = false;
  bool _pcuExceeded = false;
  String _status = 'Not connected';

  List<String> _parseIps(String input) =>
      input.trim().split(RegExp(r'[,\s]+')).where((s) => s.isNotEmpty).toList();

  bool _current(RtcEngine engine) =>
      mounted && !_closing && identical(_engine, engine);

  void _record(String message) {
    if (!mounted) return;
    final line = '${DateTime.now().toIso8601String()} $message';
    logSink.log('[LocalAccessPoint] $line');
    setState(() {
      if (_events.length == 100) _events.removeAt(0);
      _events.add(line);
    });
  }

  void _submit(Future<void> Function() action) {
    if (_busy || _closing) return;
    setState(() => _busy = true);
    _pending = () async {
      try {
        await action();
      } catch (error) {
        if (mounted) {
          setState(() => _status = 'API failed; leave/reset before retrying');
          _record('API exception: $error');
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }();
  }

  Future<void> _join() async {
    if (!_formKey.currentState!.validate()) return;
    final appId = _appId.text.trim();
    final token = _token.text.trim();
    final channel = _channel.text.trim();
    final uid = int.parse(_uid.text.trim());
    final ips = _parseIps(_aps.text);
    final engine = widget.engineFactory?.call() ?? createAgoraRtcEngine();
    _engine = engine;
    setState(() {
      _joinSucceeded = false;
      _pcuExceeded = false;
      _connectedSince = null;
      _status = 'Initializing';
    });
    await engine.initialize(RtcEngineContext(appId: appId));
    if (!mounted || _closing) return;
    _handler = RtcEngineEventHandler(
      onConnectionStateChanged: (connection, state, reason) {
        if (!_current(engine)) return;
        setState(() {
          _status = '${state.name} (${state.value()}), '
              '${reason.name} (${reason.value()})';
          _connectedSince = state == ConnectionStateType.connectionStateConnected
              ? (_connectedSince ?? DateTime.now())
              : null;
          if (state == ConnectionStateType.connectionStateFailed &&
              reason == ConnectionChangedReasonType.connectionChangedPcuExceeded) {
            _pcuExceeded = true;
          }
        });
        _record('onConnectionStateChanged: channel=${connection.channelId}, '
            'uid=${connection.localUid}, state=${state.value()} (${state.name}), '
            'reason=${reason.value()} (${reason.name})');
      },
      onJoinChannelSuccess: (connection, elapsed) {
        if (!_current(engine)) return;
        setState(() {
          _joinSucceeded = true;
          _connectedSince ??= DateTime.now();
          _status = 'Joined (onJoinChannelSuccess)';
        });
        _record('onJoinChannelSuccess: channel=${connection.channelId}, '
            'uid=${connection.localUid}, elapsed=$elapsed ms');
      },
      onLeaveChannel: (connection, stats) {
        if (!_current(engine)) return;
        setState(() {
          _connectedSince = null;
          _status = 'Left channel';
        });
        _record('onLeaveChannel: uid=${connection.localUid}');
      },
      onError: (code, message) {
        if (_current(engine)) _record('onError: $code, $message');
      },
    );
    engine.registerEventHandler(_handler!);
    await engine.setLocalAccessPoint(LocalAccessPointConfiguration(
      ipList: ips,
      ipListSize: ips.length,
      mode: LocalProxyMode.localOnly,
    ));
    if (!mounted || _closing) return;
    _record('setLocalAccessPoint applied: LocalOnly, ${ips.length} AP(s)');
    setState(() => _status = 'Join requested; waiting for callbacks');
    await engine.joinChannel(
      token: token,
      channelId: channel,
      uid: uid,
      options: const ChannelMediaOptions(
        channelProfile: ChannelProfileType.channelProfileCommunication,
        publishMicrophoneTrack: true,
        publishCameraTrack: false,
        autoSubscribeAudio: true,
        autoSubscribeVideo: false,
      ),
    );
    if (!_current(engine)) return;
    // Completing this API call is not evidence that the channel was joined.
    _record('joinChannel request accepted; result comes from callbacks');
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !_closing) setState(() {});
    });
  }

  Future<void> _reset() async {
    _timer?.cancel();
    _timer = null;
    _connectedSince = null;
    final engine = _engine;
    if (engine == null) return;
    final handler = _handler;
    if (handler != null) engine.unregisterEventHandler(handler);
    try {
      await engine.leaveChannel();
    } catch (error) {
      _record('leaveChannel exception (release still required): $error');
    }
    // Retain the handle if release fails, so cleanup can be retried.
    await engine.release();
    _engine = null;
    _handler = null;
    if (mounted) {
      setState(() => _status = 'Reset complete; ready to join again');
      _record('Engine released; next Join uses a fresh private configuration');
    }
  }

  Future<bool> _onWillPop() async {
    if (_closing) return false;
    _closing = true;
    final pending = _pending;
    final cleanup = () async {
      await pending;
      await _reset();
    }();
    _pending = cleanup;
    try {
      await cleanup;
      return true;
    } catch (error) {
      _closing = false;
      _record('Cleanup failed: $error');
      return false;
    }
  }

  @override
  void dispose() {
    _closing = true;
    _timer?.cancel();
    unawaited(_disposeWhenIdle());
    for (final controller in [_appId, _token, _channel, _uid, _aps]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _disposeWhenIdle() async {
    try {
      await _pending;
    } catch (_) {
      // An interrupted navigation may have failed cleanup; retry below.
    }
    try {
      await _reset();
    } catch (error) {
      logSink.log('[LocalAccessPoint] release failed: $error');
    }
  }

  Widget _field(String label, TextEditingController controller,
      {bool secret = false, String? Function(String?)? validator}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: ValueKey(label),
        controller: controller,
        enabled: !_busy && _engine == null && !_closing,
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        validator: validator,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const Center(child: Text('Native platforms only'));
    final online = _connectedSince == null
        ? 0
        : DateTime.now().difference(_connectedSince!).inSeconds;
    return WillPopScope(
      onWillPop: _onWillPop,
      child: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('CSD-80422 / CSD-80700: Private PCU limit'),
            const SizedBox(height: 12),
            _field('App ID', _appId,
                validator: (v) => v == null || v.trim().isEmpty ? 'App ID required' : null),
            _field('Token (optional)', _token, secret: true),
            _field('Channel', _channel,
                validator: (v) => v == null || v.trim().isEmpty ? 'Channel required' : null),
            _field('UID', _uid, validator: (v) {
              final uid = int.tryParse(v?.trim() ?? '');
              return uid == null || uid < 1 || uid > 4294967295
                  ? 'Use a unique UID from 1 to 4294967295'
                  : null;
            }),
            _field('AP IPs (comma or whitespace separated)', _aps, validator: (v) {
              final ips = _parseIps(v ?? '');
              return ips.isEmpty || ips.any((ip) => InternetAddress.tryParse(ip) == null)
                  ? 'Enter bare IP addresses without scheme or port'
                  : null;
            }),
            const Text('Mode: LocalOnly. Apply AP configuration before joinChannel. '
                'Use a validated App ID/token for this private deployment.'),
            const SizedBox(height: 12),
            Wrap(spacing: 12, children: [
              ElevatedButton(
                key: const ValueKey('join'),
                onPressed: _busy || _engine != null || _closing ? null : () => _submit(_join),
                child: const Text('Join'),
              ),
              ElevatedButton(
                key: const ValueKey('reset'),
                onPressed: _busy || _engine == null || _closing ? null : () => _submit(_reset),
                child: const Text('Leave / reset'),
              ),
            ]),
            const SizedBox(height: 12),
            SelectableText('Status: $_status'),
            Text('onJoinChannelSuccess received: $_joinSucceeded'),
            Text('PCU callback (state=5, reason=25) observed: $_pcuExceeded'),
            if (_pcuExceeded && _joinSucceeded)
              const Text('Unexpected: this attempt received both PCU failure and join success.'),
            Text('Continuously connected: $online s'),
            if (_connectedSince != null)
              Text(online >= 20 ? '20 s hold reached' : 'Keep connected for ${20 - online} more seconds'),
            const SizedBox(height: 12),
            const Text('In a test environment limited to 3 PCUs, join three clients '
                'with distinct UIDs in the same channel and hold for 20 seconds. '
                'Then join a fourth client: expect state=5 / reason=25 and no '
                'onJoinChannelSuccess. Keep the first three online. After one '
                'leaves and the server count drops, Leave / reset the rejected '
                'client, then Join again. Repeat with the alternate AP and two APs. '
                'The server controls the PCU limit and must be checked separately.'),
            const SizedBox(height: 12),
            const Text('Recent callbacks and API results (newest at bottom):'),
            SelectableText(_events.join('\n')),
          ],
        ),
      ),
    );
  }
}
