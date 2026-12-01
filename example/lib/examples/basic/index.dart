import 'package:agora_rtc_engine_example/components/config_override.dart';
import 'package:agora_rtc_engine_example/examples/basic/join_channel_video/flutter_texture_android_internal_test.dart';
import 'package:agora_rtc_engine_example/examples/basic/string_uid/string_uid.dart';

import 'camera_macro_switching/camera_macro_switching.dart';
import 'join_channel_audio/join_channel_audio.dart';
import 'join_channel_video/join_channel_video.dart';
import 'local_access_point/local_access_point.dart';
import 'package:flutter/foundation.dart';

/// Data source for basic examples
final basic = [
  {'name': 'Basic'},
  {'name': 'JoinChannelAudio', 'widget': const JoinChannelAudio()},
  {'name': 'JoinChannelVideo', 'widget': const JoinChannelVideo()},
  if (!kIsWeb)
    {'name': 'LocalAccessPoint', 'widget': const LocalAccessPoint()},
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS)
    {'name': 'CameraMacroSwitching', 'widget': const CameraMacroSwitching()},
  if (defaultTargetPlatform == TargetPlatform.android &&
      ExampleConfigOverride().isInternalTesting)
    {
      'name': 'FlutterTextureAndroidTest',
      'widget': const FlutterTextureAndroidTest()
    },
  {'name': 'StringUid', 'widget': const StringUid()}
];
