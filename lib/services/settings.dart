import 'package:flutter/foundation.dart';

import '../core/util.dart';
import '../models.dart';

class SettingsService extends ChangeNotifier {
  SettingsService._();

  static final SettingsService i = SettingsService._();

  AppSettings s = AppSettings.initial();

  Future<void> init() async {
    final Map<String, dynamic>? raw = await jsonRead(AppDirs.settingsFile);
    if (raw != null) {
      s = AppSettings.fromJson(raw);
    }
  }

  Future<void> save() async {
    await jsonWrite(AppDirs.settingsFile, s.toJson());
    notifyListeners();
  }

  Future<void> setLastBook(String id) async {
    if (s.lastBookId == id) return;
    s.lastBookId = id;
    await jsonWrite(AppDirs.settingsFile, s.toJson());
  }
}
