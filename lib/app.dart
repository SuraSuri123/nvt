import 'package:flutter/material.dart';

import 'models.dart';
import 'services/settings.dart';
import 'ui/library_screen.dart';
import 'ui/reader_settings.dart';

class NvtApp extends StatelessWidget {
  const NvtApp({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: SettingsService.i,
      builder: (BuildContext context, Widget? _) {
        final ReaderSettings r = SettingsService.i.s.reader;
        final bool dark = readerIsDark(r);
        return MaterialApp(
          title: 'NVT',
          debugShowCheckedModeBanner: false,
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF3F6DB5)),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF3F6DB5),
              brightness: Brightness.dark,
            ),
          ),
          home: const LibraryScreen(),
        );
      },
    );
  }
}
