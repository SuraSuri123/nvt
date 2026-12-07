import 'dart:convert';
import 'dart:io';

import 'native.dart';

String pjoin(String a, String b) {
  if (a.endsWith('/')) return '$a$b';
  return '$a/$b';
}

class AppDirs {
  AppDirs._();

  static String get files => Native.filesDir;
  static String get cache => Native.cacheDir;

  static String get books => pjoin(files, 'books');
  static String get settingsFile => pjoin(files, 'settings.json');

  static String bookDir(String id) => pjoin(books, id);
  static String metaFile(String id) => pjoin(bookDir(id), 'meta.json');
  static String chaptersDir(String id) => pjoin(bookDir(id), 'ch');
  static String trDir(String id) => pjoin(bookDir(id), 'tr');
  static String trStateFile(String id) => pjoin(trDir(id), 'state.json');
  static String glossaryFile(String id) => pjoin(trDir(id), 'g.json');
  static String pdfFile(String id) => pjoin(bookDir(id), 'book.pdf');

  static String chapterFile(String id, int index) {
    final String n = index.toString().padLeft(6, '0');
    return pjoin(chaptersDir(id), '$n.txt');
  }

  static String chunkFile(String id, int chapter, int chunk) {
    final String c = chapter.toString().padLeft(6, '0');
    final String k = chunk.toString().padLeft(3, '0');
    return pjoin(trDir(id), 't_${c}_$k.txt');
  }
}

Future<void> ensureDir(String path) async {
  final Directory dir = Directory(path);
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
}

int _tmpCounter = 0;

/// Writes text through a temporary file so a crash cannot leave a half file.
///
/// The temporary name is unique per call. With several translation lanes
/// running, two writes to the same target can overlap; sharing one `.tmp`
/// path would make them clobber each other and the second rename would throw.
Future<void> writeTextAtomic(String path, String text) async {
  final String unique = '${DateTime.now().microsecondsSinceEpoch}_${_tmpCounter++}';
  final File tmp = File('$path.$unique.tmp');
  try {
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(path);
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {
      // Nothing more to do; the target is untouched either way.
    }
    rethrow;
  }
}

Future<Map<String, dynamic>?> jsonRead(String path) async {
  try {
    final File file = File(path);
    if (!await file.exists()) return null;
    final String text = await file.readAsString();
    if (text.trim().isEmpty) return null;
    final Object? decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return decoded.cast<String, dynamic>();
    return null;
  } catch (_) {
    return null;
  }
}

Future<void> jsonWrite(String path, Map<String, dynamic> data) async {
  await writeTextAtomic(path, jsonEncode(data));
}

Future<String> readTextFile(String path) async {
  try {
    final File file = File(path);
    if (!await file.exists()) return '';
    return await file.readAsString();
  } catch (_) {
    return '';
  }
}

Future<void> deleteDirIfExists(String path) async {
  try {
    final Directory dir = Directory(path);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  } catch (_) {
    // Ignore.
  }
}

Future<void> deleteFileIfExists(String path) async {
  try {
    final File file = File(path);
    if (await file.exists()) {
      await file.delete();
    }
  } catch (_) {
    // Ignore.
  }
}

String fmtInt(int value) {
  final String s = value.abs().toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return value < 0 ? '-${out.toString()}' : out.toString();
}

String fmtDuration(int milliseconds) {
  if (milliseconds <= 0) return '--';
  int seconds = milliseconds ~/ 1000;
  final int hours = seconds ~/ 3600;
  seconds -= hours * 3600;
  final int minutes = seconds ~/ 60;
  seconds -= minutes * 60;
  if (hours > 0) return '${hours}h ${minutes}m';
  if (minutes > 0) return '${minutes}m ${seconds}s';
  return '${seconds}s';
}

String relTime(int millisSinceEpoch) {
  if (millisSinceEpoch <= 0) return 'never';
  final DateTime then = DateTime.fromMillisecondsSinceEpoch(millisSinceEpoch);
  final Duration diff = DateTime.now().difference(then);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 30) return '${diff.inDays}d ago';
  final String month = then.month.toString().padLeft(2, '0');
  final String day = then.day.toString().padLeft(2, '0');
  return '${then.year}-$month-$day';
}

String sanitizeFileName(String input) {
  String out = input.replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), '_').trim();
  out = out.replaceAll(RegExp(r'_+'), '_');
  if (out.isEmpty) out = 'book';
  if (out.length > 60) out = out.substring(0, 60);
  return out;
}

String stamp() {
  final DateTime now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${now.year}${two(now.month)}${two(now.day)}_${two(now.hour)}${two(now.minute)}';
}

String todayString() {
  final DateTime now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${now.year}-${two(now.month)}-${two(now.day)} ${two(now.hour)}:${two(now.minute)}';
}

/// Clamps an index so it never splits a UTF-16 surrogate pair.
int safeCut(String text, int index) {
  if (index <= 0) return 0;
  if (index >= text.length) return text.length;
  final int unit = text.codeUnitAt(index);
  // Low surrogate: step back one so the pair stays together.
  if (unit >= 0xDC00 && unit <= 0xDFFF) return index - 1;
  return index;
}
