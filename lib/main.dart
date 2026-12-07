import 'package:flutter/material.dart';

import 'app.dart';
import 'core/native.dart';
import 'core/util.dart';
import 'services/library.dart';
import 'services/settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Native.init();
  await ensureDir(AppDirs.books);
  await SettingsService.i.init();
  await LibraryService.i.init();
  if (SettingsService.i.s.reader.keepAwake) {
    await Native.keepScreenOn(true);
  }
  runApp(const NvtApp());
}
