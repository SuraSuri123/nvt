import 'dart:typed_data';

import 'package:flutter/services.dart';

class Native {
  Native._();

  static const MethodChannel _channel = MethodChannel('nvt/native');

  static String filesDir = '';
  static String cacheDir = '';

  static Future<void> init() async {
    final Map<Object?, Object?>? dirs =
        await _channel.invokeMethod<Map<Object?, Object?>>('getDirs');
    if (dirs != null) {
      filesDir = (dirs['files'] as String?) ?? '';
      cacheDir = (dirs['cache'] as String?) ?? '';
    }
  }

  static Future<PickedFile?> pickFile() async {
    final Map<Object?, Object?>? res =
        await _channel.invokeMethod<Map<Object?, Object?>>('pickFile');
    if (res == null) return null;
    return PickedFile(
      path: (res['path'] as String?) ?? '',
      name: (res['name'] as String?) ?? 'file',
      size: (res['size'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<String?> pickFolder() async {
    return _channel.invokeMethod<String>('pickFolder');
  }

  static Future<List<ScannedFile>> scanFolder(String tree) async {
    final List<Object?>? out = await _channel.invokeMethod<List<Object?>>(
      'scanFolder',
      <String, Object?>{'tree': tree},
    );
    if (out == null) return const <ScannedFile>[];
    final List<ScannedFile> files = <ScannedFile>[];
    for (final Object? entry in out) {
      if (entry is! Map) continue;
      final Map<Object?, Object?> m = entry;
      files.add(ScannedFile(
        uri: (m['uri'] as String?) ?? '',
        name: (m['name'] as String?) ?? 'file',
        size: (m['size'] as num?)?.toInt() ?? 0,
      ));
    }
    return files;
  }

  static Future<PickedFile?> copyUri(String uri) async {
    final Map<Object?, Object?>? res = await _channel.invokeMethod<Map<Object?, Object?>>(
      'copyUri',
      <String, Object?>{'uri': uri},
    );
    if (res == null) return null;
    return PickedFile(
      path: (res['path'] as String?) ?? '',
      name: (res['name'] as String?) ?? 'file',
      size: (res['size'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<String> decodeBytes(Uint8List bytes, String charset) async {
    final String? out = await _channel.invokeMethod<String>('decodeBytes', {
      'bytes': bytes,
      'charset': charset,
    });
    return out ?? '';
  }

  static Future<String> transcodeToUtf8(String path, String charset) async {
    final String? out = await _channel.invokeMethod<String>('transcodeToUtf8', {
      'path': path,
      'charset': charset,
    });
    if (out == null || out.isEmpty) {
      throw Exception('Could not convert the file to UTF-8.');
    }
    return out;
  }

  static Future<List<String>> zipList(String path) async {
    final List<Object?>? out =
        await _channel.invokeMethod<List<Object?>>('zipList', {'path': path});
    if (out == null) return const <String>[];
    return out.map((Object? e) => e as String).toList();
  }

  static Future<Uint8List> zipRead(String path, String entry) async {
    final Uint8List? out = await _channel.invokeMethod<Uint8List>(
      'zipRead',
      {'path': path, 'entry': entry},
    );
    return out ?? Uint8List(0);
  }

  static Future<int> pdfOpen(String path) async {
    final int? pages = await _channel.invokeMethod<int>('pdfOpen', {'path': path});
    return pages ?? 0;
  }

  static Future<Uint8List> pdfPage(int index, int width) async {
    final Uint8List? out = await _channel.invokeMethod<Uint8List>(
      'pdfPage',
      {'index': index, 'width': width},
    );
    return out ?? Uint8List(0);
  }

  static Future<void> pdfClose() async {
    await _channel.invokeMethod<bool>('pdfClose');
  }

  static Future<String> saveDownload(String name, String content) async {
    final String? out = await _channel.invokeMethod<String>('saveDownload', {
      'name': name,
      'content': content,
    });
    return out ?? name;
  }

  static Future<void> keepScreenOn(bool on) async {
    try {
      await _channel.invokeMethod<bool>('keepScreenOn', {'on': on});
    } catch (_) {
    }
  }
}

class PickedFile {
  const PickedFile({required this.path, required this.name, required this.size});

  final String path;
  final String name;
  final int size;
}

class ScannedFile {
  const ScannedFile({required this.uri, required this.name, required this.size});

  final String uri;
  final String name;
  final int size;
}
