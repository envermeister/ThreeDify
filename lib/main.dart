import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/platform_info.dart';
import 'core/recents_store.dart';
import 'core/stereo_settings.dart';
import 'emitter/emitter.dart';
import 'render/stereo_shaders.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  if (isDesktop) {
    await windowManager.ensureInitialized();
    await windowManager.setTitle('ThreeDify');
    await windowManager.setMinimumSize(const Size(720, 480));
  }
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      const ['edge264-mvc'],
      await rootBundle.loadString(
        'native/third_party/edge264mvc/LICENSE_BSD.txt',
      ),
    );
  });
  final prefs = await SharedPreferences.getInstance();
  final settings = StereoSettingsStore(
    prefs,
    defaults: defaultStereoSettings(),
  );
  runApp(
    ThreeDifyApp(
      services: AppServices(
        shaders: await StereoShaders.load(),
        settings: settings,
        recents: RecentsStore(prefs),
        emitter: Emitter(settings),
      ),
    ),
  );
}
