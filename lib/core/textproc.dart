import 'dart:convert';
import 'dart:typed_data';

import 'native.dart';
import 'util.dart';

// ---------------------------------------------------------------- encoding

bool _looksUtf8(Uint8List bytes) {
  try {
    utf8.decode(bytes, allowMalformed: false);
    return true;
  } catch (_) {
    return false;
  }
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

/// Detects the encoding of a Chinese text file and decodes it.
Future<String> decodeAuto(Uint8List bytes) async {
  if (bytes.isEmpty) return '';

  // UTF-8 BOM
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  // UTF-16 LE / BE BOM
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _decodeUtf16(bytes.sublist(2), true);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _decodeUtf16(bytes.sublist(2), false);
  }

  final Uint8List sample =
      bytes.length > 200000 ? Uint8List.sublistView(bytes, 0, 200000) : bytes;

  if (_looksUtf8(sample)) {
    return utf8.decode(bytes, allowMalformed: true);
  }

  // Legacy Chinese encodings: compare GB18030 against Big5.
  String gb = '';
  String big5 = '';
  try {
    gb = await Native.decodeBytes(sample, 'GB18030');
  } catch (_) {}
  try {
    big5 = await Native.decodeBytes(sample, 'Big5');
  } catch (_) {}

  final double gbScore = _cjkScore(gb);
  final double big5Score = _cjkScore(big5);
  final String charset = big5Score > gbScore + 0.05 ? 'Big5' : 'GB18030';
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

// ------------------------------------------------------------------- html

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

/// Very small XHTML to plain text conversion, good enough for EPUB chapters.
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

// -------------------------------------------------------------- xml helpers

/// Reads an attribute value handling both quote styles.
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
    // Keep as-is.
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

// ------------------------------------------------------------- chapter split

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

/// Volume banners such as "第一卷 序章" match the chapter pattern but carry no
/// body text. Folding them into the chapter that follows avoids 10-character
/// chapters, each of which would otherwise cost its own translation request.
List<(String, String)> _mergeStubs(List<(String, String)> input) {
  const int minBody = 40;
  final List<(String, String)> out = <(String, String)>[];
  int i = 0;
  while (i < input.length) {
    final (String, String) current = input[i];
    if (current.$2.trim().length < minBody && i + 1 < input.length) {
      final (String, String) next = input[i + 1];
      out.add((current.$1, '${current.$2.trim()}\n\n${next.$2.trim()}'));
      i += 2;
      continue;
    }
    out.add(current);
    i++;
  }
  return out;
}

class SplitInput {
  const SplitInput(this.text, this.isMarkdown, this.fallbackTitle);
  final String text;
  final bool isMarkdown;
  final String fallbackTitle;
}

/// Splits a whole book into (title, body) chapters. Runs inside an isolate.
List<(String, String)> splitChaptersImpl(SplitInput input) {
  final String text = input.text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final List<(String, String)> out = <(String, String)>[];

  if (input.isMarkdown) {
    final List<Match> heads = _mdHeadingRe.allMatches(text).toList();
    if (heads.length >= 2) {
      for (int i = 0; i < heads.length; i++) {
        final int start = heads[i].start;
        final int end = i + 1 < heads.length ? heads[i + 1].start : text.length;
        final String title = heads[i].group(1)!.trim();
        final String body = text.substring(start, end).trim();
        if (body.isEmpty) continue;
        out.add((title.isEmpty ? 'Section ${i + 1}' : title, body));
      }
      if (out.isNotEmpty) return _mergeStubs(out);
    }
  }

  final List<Match> matches = _chapterRe.allMatches(text).toList();
  if (matches.length >= 3) {
    final int firstStart = matches.first.start;
    if (firstStart > 40) {
      final String head = text.substring(0, firstStart).trim();
      if (head.isNotEmpty) out.add(('Front matter', head));
    }
    for (int i = 0; i < matches.length; i++) {
      final int start = matches[i].start;
      final int end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      final String body = text.substring(start, end).trim();
      if (body.isEmpty) continue;
      String title = matches[i].group(0)!.trim();
      if (title.length > 60) title = title.substring(0, 60);
      out.add((title, body));
    }
    if (out.isNotEmpty) return _mergeStubs(out);
  }

  // Fallback: fixed size blocks cut at a line break.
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
    final String body = text.substring(pos, end).trim();
    if (body.isNotEmpty) {
      out.add(('${input.fallbackTitle} $index', body));
      index++;
    }
    pos = end;
  }

  if (out.isEmpty && text.trim().isNotEmpty) {
    out.add((input.fallbackTitle, text.trim()));
  }
  return out;
}

// -------------------------------------------------------------- chunk cuts

/// Computes chunk boundaries for one chapter, preferring paragraph breaks.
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
