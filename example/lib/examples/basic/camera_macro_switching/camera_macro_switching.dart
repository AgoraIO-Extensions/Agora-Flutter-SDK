import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:agora_rtc_engine_example/components/log_sink.dart';
import 'package:agora_rtc_engine_example/config/agora.config.dart' as config;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

enum _MacroMode { sdkDefault, allow, restrict }

/// Demonstrates automatic rear-camera lens switching on supported iOS devices.
class CameraMacroSwitching extends StatefulWidget {
  const CameraMacroSwitching({Key? key}) : super(key: key);

  @override
  State<CameraMacroSwitching> createState() => _CameraMacroSwitchingState();
}

class _CameraMacroSwitchingState extends State<CameraMacroSwitching> {
  _MacroMode _mode = _MacroMode.sdkDefault;
  RtcEngine? _engine;
  VideoViewController? _controller;
  Future<void> _operation = Future<void>.value();
  bool _busy = false;
  bool _closing = false;
  String? _error;

  bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  bool? get _allowAutoMacroSwitching {
    switch (_mode) {
      case _MacroMode.sdkDefault:
        return null;
      case _MacroMode.allow:
        return true;
      case _MacroMode.restrict:
        return false;
    }
  }

  void _showError(Object error) {
    logSink.log('[CameraMacroSwitching] $error');
    if (mounted) {
      setState(() => _error = error.toString());
    }
  }

  Future<void> _releaseEngine(RtcEngine engine) async {
    try {
      await engine.stopPreview();
    } catch (error) {
      // Release must still run if preview never started or already stopped.
      logSink.log('[CameraMacroSwitching] stopPreview: $error');
    }
    await engine.release();
  }

  Future<void> _startPreview() async {
    if (!_supported || _busy || _closing || _engine != null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    RtcEngine? pendingEngine;
    try {
      // A fresh engine also resets a previously explicit value to SDK default.
      final engine = createAgoraRtcEngine();
      pendingEngine = engine;
      await engine.initialize(RtcEngineContext(appId: config.appId));
      engine.registerEventHandler(RtcEngineEventHandler(
        onError: (code, message) {
          if (mounted && !_closing) {
            _showError('$code: $message');
          }
        },
      ));
      // Configure before enableVideo: iOS applies this when capture starts.
      await engine.setCameraCapturerConfiguration(CameraCapturerConfiguration(
        cameraDirection: CameraDirection.cameraRear,
        allowAutoMacroSwitching: _allowAutoMacroSwitching,
      ));
      await engine.enableVideo();
      await engine.startPreview();
      if (!mounted || _closing) return;
      setState(() {
        _engine = engine;
        _controller = VideoViewController(
          rtcEngine: engine,
          canvas: const VideoCanvas(uid: 0),
        );
      });
      pendingEngine = null;
    } catch (error) {
      _showError(error);
    } finally {
      if (pendingEngine != null) {
        try {
          await _releaseEngine(pendingEngine);
        } catch (error) {
          _showError(error);
          // Keep the handle so Stop/back can retry a failed release.
          _engine = pendingEngine;
        }
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _stopPreview() async {
    final engine = _engine;
    if (engine == null) return true;
    setState(() {
      _busy = true;
      _controller = null;
    });
    // Detach the platform view before releasing its engine.
    await WidgetsBinding.instance.endOfFrame;
    try {
      await _releaseEngine(engine);
      _engine = null;
      return true;
    } catch (error) {
      _showError(error);
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _togglePreview() async {
    if (_engine == null) {
      await _startPreview();
    } else {
      await _stopPreview();
    }
  }

  Future<bool> _onWillPop() async {
    if (_closing) return false;
    _closing = true;
    final pending = _operation;
    final stopping = () async {
      await pending;
      if (!mounted) return true;
      return _stopPreview();
    }();
    _operation = stopping.then<void>((_) {});
    final stopped = await stopping;
    if (!stopped) _closing = false;
    return stopped;
  }

  @override
  void dispose() {
    _closing = true;
    unawaited(_disposeWhenIdle());
    super.dispose();
  }

  Future<void> _disposeWhenIdle() async {
    await _operation;
    final engine = _engine;
    _engine = null;
    if (engine != null) {
      try {
        await _releaseEngine(engine);
      } catch (error) {
        logSink.log('[CameraMacroSwitching] release: $error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported) {
      return const Center(
          child: Text('This example is available on iOS only.'));
    }
    final controller = _controller;
    return WillPopScope(
      onWillPop: _onWillPop,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Requires iOS 15+ and a rear camera that supports automatic lens '
            'switching. Move an object close to the camera to compare modes.',
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<_MacroMode>(
            value: _mode,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'allowAutoMacroSwitching',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(
                value: _MacroMode.sdkDefault,
                child: Text('SDK default (not set)'),
              ),
              DropdownMenuItem(
                value: _MacroMode.allow,
                child: Text('true - Allow automatic switching'),
              ),
              DropdownMenuItem(
                value: _MacroMode.restrict,
                child: Text('false - Restrict automatic switching'),
              ),
            ],
            onChanged: _busy || _engine != null
                ? null
                : (value) {
                    if (value != null) setState(() => _mode = value);
                  },
          ),
          const SizedBox(height: 8),
          const Text(
            'Stop preview before changing the setting, then start again. '
            'Each start uses a fresh engine and the rear camera. '
            'SDK default omits the parameter; the native default is false. '
            'Zooming can still switch lenses when false.',
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _busy ? null : () => _operation = _togglePreview(),
            child: Text(_busy
                ? 'Please wait...'
                : _engine == null
                    ? 'Start preview'
                    : 'Stop preview'),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(_error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          const SizedBox(height: 16),
          AspectRatio(
            aspectRatio: 3 / 4,
            child: controller == null
                ? const ColoredBox(
                    color: Colors.black,
                    child: Center(
                      child: Text('Preview stopped',
                          style: TextStyle(color: Colors.white)),
                    ),
                  )
                : AgoraVideoView(
                    key: ObjectKey(controller),
                    controller: controller,
                  ),
          ),
        ],
      ),
    );
  }
}
