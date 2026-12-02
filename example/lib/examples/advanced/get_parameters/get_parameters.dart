import 'dart:async';
import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/config/agora.config.dart' as config;
import 'package:flutter/material.dart';

/// Reads the native SDK's private parameters for internal QA testing.
class GetParameters extends StatefulWidget {
  const GetParameters({Key? key}) : super(key: key);

  @override
  State<GetParameters> createState() => _GetParametersState();
}

class _GetParametersState extends State<GetParameters> {
  static const _types = [
    'bool',
    'int',
    'uint',
    'number',
    'string',
    'object',
    'array'
  ];

  final _keyController = TextEditingController();
  final _argsController = TextEditingController();
  final _parametersController = TextEditingController();

  late final RtcEngine _engine;
  Future<void>? _pendingOperation;
  bool _initialized = false;
  bool _joinRequested = false;
  String _type = 'bool';
  String _channelStatus = 'Channel not joined';
  String? _result = 'Initializing engine…';

  @override
  void initState() {
    super.initState();
    _engine = createAgoraRtcEngine();
    _run('Initialize', () async {
      await _engine.initialize(RtcEngineContext(appId: config.appId));
      if (mounted) {
        _engine.registerEventHandler(RtcEngineEventHandler(
          onJoinChannelSuccess: (_, __) {
            if (mounted) {
              setState(() => _channelStatus = 'Channel joined');
            }
          },
          onConnectionStateChanged: (_, state, reason) {
            if (!mounted || !_joinRequested) return;
            if (state == ConnectionStateType.connectionStateFailed ||
                state == ConnectionStateType.connectionStateDisconnected) {
              setState(() {
                _channelStatus =
                    'Channel disconnected (reason ${reason.value()})';
              });
            }
          },
        ));
        _initialized = true;
      }
      return null;
    });
  }

  void _run(String action, Future<String?> Function() operation) {
    final pendingOperation = _completeOperation(action, operation);
    setState(() {
      _pendingOperation = pendingOperation;
    });
  }

  Future<void> _completeOperation(
      String action, Future<String?> Function() operation) async {
    String? result;
    try {
      result = await operation();
    } on AgoraRtcException catch (error) {
      result = '$action failed (code ${error.code})';
    } catch (error) {
      result = '$action failed: $error';
    }
    if (!mounted) return;
    setState(() {
      _result = result;
      _pendingOperation = null;
    });
  }

  void _joinChannel() {
    _run('joinChannel', () async {
      _joinRequested = true;
      _channelStatus = 'Joining channel…';
      try {
        await _engine.joinChannel(
          token: config.token,
          channelId: config.channelId,
          uid: config.uid,
          options: const ChannelMediaOptions(
            channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
            clientRoleType: ClientRoleType.clientRoleAudience,
            autoSubscribeAudio: false,
            autoSubscribeVideo: false,
          ),
        );
      } catch (_) {
        _joinRequested = false;
        _channelStatus = 'Channel not joined';
        rethrow;
      }
      return null;
    });
  }

  void _read() {
    final key = _keyController.text;
    final type = _type;
    final args = _argsController.text;
    _run('getParameters', () async {
      final value = await _engine.getParameters(
        key,
        type,
        args: type == 'array' && args.isNotEmpty ? args : null,
      );
      return 'Value: ${const JsonEncoder.withIndent('  ').convert(value)}';
    });
  }

  void _write() {
    final parameters = _parametersController.text;
    _run('setParameters', () async {
      await _engine.setParameters(parameters);
      return 'setParameters succeeded';
    });
  }

  @override
  void dispose() {
    _keyController.dispose();
    _argsController.dispose();
    _parametersController.dispose();
    unawaited(_releaseEngine());
    super.dispose();
  }

  Future<void> _releaseEngine() async {
    final pendingOperation = _pendingOperation;
    if (pendingOperation != null) await pendingOperation;
    await _engine.release();
  }

  @override
  Widget build(BuildContext context) {
    final canCallEngine = _initialized && _pendingOperation == null;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Internal QA use only'),
        const SizedBox(height: 12),
        if (_initialized) const Text('Engine initialized'),
        Text(_channelStatus),
        ElevatedButton(
          onPressed: canCallEngine && !_joinRequested ? _joinChannel : null,
          child: const Text('Join Channel'),
        ),
        TextField(
          controller: _keyController,
          decoration: const InputDecoration(labelText: 'Parameter key'),
          autocorrect: false,
        ),
        DropdownButtonFormField<String>(
          value: _type,
          decoration: const InputDecoration(labelText: 'Parameter type'),
          items: [
            for (final type in _types)
              DropdownMenuItem(value: type, child: Text(type)),
          ],
          onChanged:
              canCallEngine ? (type) => setState(() => _type = type!) : null,
        ),
        if (_type == 'array')
          TextField(
            controller: _argsController,
            decoration:
                const InputDecoration(labelText: 'Optional args for array'),
            autocorrect: false,
          ),
        ElevatedButton(
          onPressed: canCallEngine ? _read : null,
          child: const Text('Read with getParameters'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _parametersController,
          decoration: const InputDecoration(labelText: 'setParameters JSON'),
          minLines: 2,
          maxLines: 6,
          autocorrect: false,
        ),
        ElevatedButton(
          onPressed: canCallEngine ? _write : null,
          child: const Text('Write with setParameters'),
        ),
        const SizedBox(height: 12),
        if (_result != null) SelectableText(_result!),
      ],
    );
  }
}
