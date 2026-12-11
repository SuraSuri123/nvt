import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'native.dart';
import 'util.dart';

bool _looksUtf8(Uint8List bytes) {
  try {
    utf8.decode(bytes, allowMalformed: false);
    return true;
  } catch (_) {
    return false;
  }
}

Uint8List _completeUtf8Prefix(Uint8List bytes) {
  final int n = bytes.length;
  for (int back = 1; back <= 4 && back <= n; back++) {
    final int b = bytes[n - back];
    if ((b & 0xC0) == 0x80) continue;
    int need = 1;
    if ((b & 0xE0) == 0xC0) {
      need = 2;
    } else if ((b & 0xF0) == 0xE0) {
      need = 3;
    } else if ((b & 0xF8) == 0xF0) {
      need = 4;
    }
    if (back < need) return Uint8List.sublistView(bytes, 0, n - back);
    return bytes;
  }
  return bytes;
}

Future<String> _pickLegacyCharset(Uint8List sample) async {
  String gb = '';
  String big5 = '';
  try {
    gb = await Native.decodeBytes(sample, 'GB18030');
  } catch (_) {}
  try {
    big5 = await Native.decodeBytes(sample, 'Big5');
  } catch (_) {}
  return _cjkScore(big5) > _cjkScore(gb) + 0.05 ? 'Big5' : 'GB18030';
}

class FileEncoding {
  const FileEncoding(this.charset, this.skipBytes);

  final String charset;
  final int skipBytes;

  bool get isUtf8 => charset == 'UTF-8';
}

Future<FileEncoding> detectFileEncoding(String path) async {
  const int sampleSize = 262144;
  final RandomAccessFile raf = await File(path).open();
  Uint8List sample;
  int total;
  try {
    total = await raf.length();
    sample = await raf.read(sampleSize);
  } finally {
    await raf.close();
  }
  if (sample.isEmpty) return const FileEncoding('UTF-8', 0);

  if (sample.length >= 3 && sample[0] == 0xEF && sample[1] == 0xBB && sample[2] == 0xBF) {
    return const FileEncoding('UTF-8', 3);
  }
  if (sample.length >= 2 &&
      ((sample[0] == 0xFF && sample[1] == 0xFE) || (sample[0] == 0xFE && sample[1] == 0xFF))) {
    return const FileEncoding('UTF-16', 0);
  }

  final Uint8List probe = total > sample.length ? _completeUtf8Prefix(sample) : sample;
  if (_looksUtf8(probe)) return const FileEncoding('UTF-8', 0);
  return FileEncoding(await _pickLegacyCharset(sample), 0);
}

double _cjkScore(String text) {
  if (text.isEmpty) return 0;
  int good = 0;
  int bad = 0;
  final int limit = text.length < 40000 ? text.length : 40000;
  for (int i = 0; i < limit; i++) {
    final int c = text.codeUnitAt(i);
    if (c == 0xFFFD) {
      bad += 3;
    } else if (c >= 0x4E00 && c <= 0x9FFF) {
      good++;
    } else if (c >= 0x3000 && c <= 0x303F) {
      good++;
    } else if (c >= 0xFF00 && c <= 0xFFEF) {
      good++;
    } else if (c < 0x20 && c != 0x09 && c != 0x0A && c != 0x0D) {
      bad += 2;
    }
  }
  final int total = good + bad;
  if (total == 0) return 0;
  return good / (total + 1);
}

Future<String> decodeAuto(Uint8List bytes) async {
  if (bytes.isEmpty) return '';

  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }

  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _decodeUtf16(bytes.sublist(2), true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _decodeUtf16(bytes.sublist(2), false);
  }

  final Uint8List sample = bytes.length > 200000
      ? _completeUtf8Prefix(Uint8List.sublistView(bytes, 0, 200000))
      : bytes;

  if (_looksUtf8(sample)) {
    return utf8.decode(bytes, allowMalformed: true);
  }

  final String charset = await _pickLegacyCharset(sample);
  try {
    return await Native.decodeBytes(bytes, charset);
  } catch (_) {
    return utf8.decode(bytes, allowMalformed: true);
  }
}

String _decodeUtf16(Uint8List bytes, bool littleEndian) {
  final int count = bytes.length ~/ 2;
  final List<int> units = List<int>.filled(count, 0);
  for (int i = 0; i < count; i++) {
    final int a = bytes[i * 2];
    final int b = bytes[i * 2 + 1];
    units[i] = littleEndian ? (b << 8) | a : (a << 8) | b;
  }
  return String.fromCharCodes(units);
}

const Map<String, String> _entities = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': ' ',
  'ldquo': '\u201C',
  'rdquo': '\u201D',
  'lsquo': '\u2018',
  'rsquo': '\u2019',
  'hellip': '\u2026',
  'mdash': '\u2014',
  'ndash': '\u2013',
  'middot': '\u00B7',
};

String decodeEntities(String input) {
  if (!input.contains('&')) return input;
  return input.replaceAllMapped(RegExp(r'&(#x?[0-9A-Fa-f]+|[A-Za-z]+);'), (Match m) {
    final String body = m.group(1)!;
    if (body.startsWith('#')) {
      try {
        final int code = body.startsWith('#x') || body.startsWith('#X')
            ? int.parse(body.substring(2), radix: 16)
            : int.parse(body.substring(1));
        if (code > 0 && code <= 0x10FFFF) return String.fromCharCode(code);
      } catch (_) {
        return m.group(0)!;
      }
      return m.group(0)!;
    }
    final String? value = _entities[body.toLowerCase()];
    return value ?? m.group(0)!;
  });
}

String htmlToText(String html) {
  String s = html;
  s = s.replaceAll(RegExp(r'<\s*(script|style|head)[^>]*>[\s\S]*?<\s*/\s*\1\s*>',
      caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  s = s.replaceAll(RegExp(r'<\s*br\s*/?\s*>', caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<\s*/\s*(p|div|h[1-6]|li|tr|section|article)\s*>',
      caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<\s*(p|div|h[1-6]|li|tr|section|article)[^>]*>',
      caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<[^>]*>'), '');
  s = decodeEntities(s);
  s = s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  s = s.replaceAll('\u00A0', ' ');
  final List<String> lines = s.split('\n');
  final StringBuffer out = StringBuffer();
  int blank = 0;
  for (final String raw in lines) {
    final String line = raw.trim();
    if (line.isEmpty) {
      blank++;
      if (blank <= 1) out.write('\n');
      continue;
    }
    blank = 0;
    out.write(line);
    out.write('\n');
  }
  return out.toString().trim();
}

String? attrOf(String tag, String name) {
  final RegExp re = RegExp('$name\\s*=\\s*("([^"]*)"|\'([^\']*)\')',
      caseSensitive: false);
  final Match? m = re.firstMatch(tag);
  if (m == null) return null;
  return m.group(2) ?? m.group(3);
}

List<String> tagsNamed(String xml, String tagName) {
  final RegExp re = RegExp('<\\s*(?:[A-Za-z0-9_]+:)?$tagName\\b[^>]*>',
      caseSensitive: false);
  return re.allMatches(xml).map((Match m) => m.group(0)!).toList();
}

String resolveHref(String basePath, String href) {
  String h = href.split('#').first;
  try {
    h = Uri.decodeComponent(h);
  } catch (_) {
  }
  if (h.startsWith('/')) h = h.substring(1);
  final List<String> baseParts = basePath.split('/');
  if (baseParts.isNotEmpty) baseParts.removeLast();
  for (final String part in h.split('/')) {
    if (part == '.' || part.isEmpty) continue;
    if (part == '..') {
      if (baseParts.isNotEmpty) baseParts.removeLast();
      continue;
    }
    baseParts.add(part);
  }
  return baseParts.join('/');
}

final RegExp _chapterRe = RegExp(
  r'^[ \t\u3000]*('
  r'第[0-9零一二三四五六七八九十百千两]{1,12}[章卷回节節部集篇]'
  r'|[Cc]hapter\s+[0-9IVXLC]+'
  r'|CHAPTER\s+[0-9IVXLC]+'
  r'|楔子|序章|序言|引子|后记|後記|尾声|尾聲|番外'
  r')[^\n]{0,60}$',
  multiLine: true,
);

final RegExp _mdHeadingRe = RegExp(r'^#{1,6}[ \t]+([^\n]{1,80})$', multiLine: true);

typedef ChapterBound = (String, int, int);

List<ChapterBound> _mergeStubs(String text, List<ChapterBound> input) {
  const int minBody = 40;
  final List<ChapterBound> out = <ChapterBound>[];
  int i = 0;
  while (i < input.length) {
    final ChapterBound current = input[i];
    final int length = text.substring(current.$2, current.$3).trim().length;
    if (length < minBody && i + 1 < input.length) {
      final ChapterBound next = input[i + 1];
      out.add((current.$1, current.$2, next.$3));
      i += 2;
      continue;
    }
    out.add(current);
    i++;
  }
  return out;
}

bool _hasText(String text, int start, int end) =>
    text.substring(start, end).trim().isNotEmpty;

List<ChapterBound> capBounds(String text, List<ChapterBound> bounds, {int maxChars = 60000}) {
  const int target = 9000;
  final List<ChapterBound> out = <ChapterBound>[];
  for (final ChapterBound b in bounds) {
    if (b.$3 - b.$2 <= maxChars) {
      out.add(b);
      continue;
    }
    int pos = b.$2;
    int part = 1;
    while (pos < b.$3) {
      int end = pos + target;
      if (end >= b.$3) {
        end = b.$3;
      } else {
        final int nl = text.lastIndexOf('\n', end);
        end = nl > pos + (target ~/ 2) ? nl + 1 : safeCut(text, end);
        if (end <= pos) end = b.$3;
      }
      if (_hasText(text, pos, end)) {
        out.add((part == 1 ? b.$1 : '${b.$1} ($part)', pos, end));
        part++;
      }
      pos = end;
    }
  }
  return out;
}

List<ChapterBound> splitBounds(String text, bool isMarkdown, String fallbackTitle) {
  final List<ChapterBound> out = <ChapterBound>[];

  if (isMarkdown) {
    final List<Match> heads = _mdHeadingRe.allMatches(text).toList();
    if (heads.length >= 2) {
      for (int i = 0; i < heads.length; i++) {
        final int start = heads[i].start;
        final int end = i + 1 < heads.length ? heads[i + 1].start : text.length;
        if (!_hasText(text, start, end)) continue;
        final String title = heads[i].group(1)!.trim();
        out.add((title.isEmpty ? 'Section ${i + 1}' : title, start, end));
      }
      if (out.isNotEmpty) return capBounds(text, _mergeStubs(text, out));
    }
  }

  final List<Match> matches = _chapterRe.allMatches(text).toList();
  if (matches.length >= 3) {
    final int firstStart = matches.first.start;
    if (firstStart > 40 && _hasText(text, 0, firstStart)) {
      out.add(('Front matter', 0, firstStart));
    }
    for (int i = 0; i < matches.length; i++) {
      final int start = matches[i].start;
      final int end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      if (!_hasText(text, start, end)) continue;
      String title = matches[i].group(0)!.trim();
      if (title.length > 60) title = title.substring(0, 60);
      out.add((title, start, end));
    }
    if (out.isNotEmpty) return capBounds(text, _mergeStubs(text, out));
  }

  const int target = 9000;
  int pos = 0;
  int index = 1;
  while (pos < text.length) {
    int end = pos + target;
    if (end >= text.length) {
      end = text.length;
    } else {
      final int nl = text.lastIndexOf('\n', end);
      if (nl > pos + (target ~/ 2)) {
        end = nl + 1;
      } else {
        end = safeCut(text, end);
      }
    }
    if (_hasText(text, pos, end)) {
      out.add(('$fallbackTitle $index', pos, end));
      index++;
    }
    pos = end;
  }
  return out;
}

class TextImportJob {
  const TextImportJob({
    required this.sourcePath,
    required this.skipBytes,
    required this.chaptersDir,
    required this.isMarkdown,
    required this.fallbackTitle,
  });

  final String sourcePath;
  final int skipBytes;
  final String chaptersDir;
  final bool isMarkdown;
  final String fallbackTitle;
}

Future<String> _readUtf8Normalized(String path, int skipBytes) async {
  final StringBuffer buffer = StringBuffer();
  bool pendingCr = false;
  await for (final String part in File(path)
      .openRead(skipBytes)
      .transform(const Utf8Decoder(allowMalformed: true))) {
    String s = part;
    if (pendingCr) {
      s = '\r$s';
      pendingCr = false;
    }
    if (s.endsWith('\r')) {
      pendingCr = true;
      s = s.substring(0, s.length - 1);
    }
    buffer.write(s.replaceAll('\r\n', '\n').replaceAll('\r', '\n'));
  }
  if (pendingCr) buffer.write('\n');
  return buffer.toString();
}

Future<(List<String>, List<int>)> importTextFile(TextImportJob job) async {
  String text = await _readUtf8Normalized(job.sourcePath, job.skipBytes);
  if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) text = text.substring(1);

  final List<ChapterBound> bounds = splitBounds(text, job.isMarkdown, job.fallbackTitle);
  final List<String> titles = <String>[];
  final List<int> lens = <int>[];
  for (final ChapterBound b in bounds) {
    final String body = text.substring(b.$2, b.$3).trim();
    if (body.isEmpty) continue;
    final int index = titles.length;
    await writeTextAtomic(pjoin(job.chaptersDir, chapterFileName(index)), body);
    titles.add(b.$1);
    lens.add(body.length);
  }
  return (titles, lens);
}

int _jsonIndex(Object? v) {
  if (v is num) return v.isFinite ? v.toInt() : 1 << 30;
  if (v is String) return int.tryParse(v.trim()) ?? 1 << 30;
  return 1 << 30;
}

String _jsonText(Object? v) => v is String ? v.trim() : '';

Future<(List<String>, List<int>)> importJsonNovel(TextImportJob job) async {
  String raw = await _readUtf8Normalized(job.sourcePath, job.skipBytes);
  if (raw.isNotEmpty && raw.codeUnitAt(0) == 0xFEFF) raw = raw.substring(1);

  final Object? root;
  try {
    root = jsonDecode(raw);
  } on FormatException catch (e) {
    throw Exception('This JSON file is not valid JSON: ${e.message}');
  }
  raw = '';

  final Object? chapters = root is Map ? root['chapters'] : null;
  final List<Object?> entries;
  if (chapters is Map) {
    entries = chapters.values.toList();
  } else if (chapters is List) {
    entries = chapters;
  } else {
    throw Exception('This JSON file has no "chapters" list, so NVT cannot read it.');
  }

  final List<(int, int, int, Map<dynamic, dynamic>)> items = <(int, int, int, Map<dynamic, dynamic>)>[];
  for (int i = 0; i < entries.length; i++) {
    final Object? e = entries[i];
    if (e is! Map) continue;
    if (_jsonText(e['content']).isEmpty) continue;
    items.add((_jsonIndex(e['volumeIndex']), _jsonIndex(e['chapterIndex']), i, e));
  }
  if (items.isEmpty) {
    throw Exception('No chapter in this JSON file has any "content" text.');
  }
  items.sort(((int, int, int, Map<dynamic, dynamic>) a, (int, int, int, Map<dynamic, dynamic>) b) {
    if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
    if (a.$2 != b.$2) return a.$2.compareTo(b.$2);
    return a.$3.compareTo(b.$3);
  });

  final Set<String> volumes = <String>{
    for (final (int, int, int, Map<dynamic, dynamic>) item in items) _jsonText(item.$4['volume']),
  };
  final bool showVolume = volumes.length > 1;

  final List<String> titles = <String>[];
  final List<int> lens = <int>[];
  for (final (int, int, int, Map<dynamic, dynamic>) item in items) {
    final Map<dynamic, dynamic> e = item.$4;
    final String body = _jsonText(e['content']).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    String title = _jsonText(e['title']).replaceAll(RegExp(r'\s+'), ' ');
    if (title.isEmpty) title = '${job.fallbackTitle} ${titles.length + 1}';
    final String volume = _jsonText(e['volume']).replaceAll(RegExp(r'\s+'), ' ');
    if (showVolume && volume.isNotEmpty && !title.startsWith(volume)) {
      title = '$volume · $title';
    }
    if (title.length > 80) title = title.substring(0, safeCut(title, 80));

    for (final ChapterBound b in capBounds(body, <ChapterBound>[(title, 0, body.length)])) {
      final String piece = body.substring(b.$2, b.$3).trim();
      if (piece.isEmpty) continue;
      await writeTextAtomic(pjoin(job.chaptersDir, chapterFileName(titles.length)), piece);
      titles.add(b.$1);
      lens.add(piece.length);
    }
  }
  return (titles, lens);
}

List<int> computeCuts(String text, int chunkChars) {
  final List<int> cuts = <int>[];
  final int size = chunkChars < 400 ? 400 : chunkChars;
  int pos = 0;
  cuts.add(0);
  while (pos < text.length) {
    int end = pos + size;
    if (end >= text.length) {
      end = text.length;
    } else {
      final int minimum = pos + (size * 0.6).round();
      final int nl = text.lastIndexOf('\n', end);
      if (nl > minimum) {
        end = nl + 1;
      } else {
        final int stop = text.lastIndexOf(RegExp(r'[。！？”…]'), end);
        if (stop > minimum) {
          end = stop + 1;
        } else {
          end = safeCut(text, end);
        }
      }
      if (end <= pos) end = safeCut(text, pos + size);
      if (end <= pos) end = text.length;
    }
    cuts.add(end);
    pos = end;
  }
  if (cuts.length < 2) {
    return <int>[0, text.length];
  }
  return cuts;
}
