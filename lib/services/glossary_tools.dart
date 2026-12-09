import 'dart:io';
import 'dart:typed_data';

import '../core/native.dart';
import '../core/textproc.dart';
import '../core/util.dart';
import '../models.dart';

class TermVariant {
  const TermVariant({
    required this.text,
    required this.inMisses,
    required this.global,
  });

  final String text;

  final int inMisses;

  final int global;

  double get exclusivity => global <= 0 ? 0 : inMisses / global;

  double get score => inMisses * exclusivity;

  bool get confident => inMisses >= 3 && exclusivity >= 0.7;
}

class GlossaryIssue {
  const GlossaryIssue({
    required this.kind,
    required this.title,
    required this.detail,
    this.zh = '',
    this.en = '',
    this.chapter = -1,
    this.variants = const <TermVariant>[],
  });

  final String kind;
  final String title;
  final String detail;

  final String zh;
  final String en;
  final int chapter;

  final List<TermVariant> variants;

  TermVariant? get best => variants.isEmpty ? null : variants.first;
}

final RegExp _capitalRun = RegExp(
  "[A-Z][A-Za-z'\u2019\\-]+(?:\\s+[A-Z][A-Za-z'\u2019\\-]+){0,2}",
);

const Set<String> _sentenceStarters = <String>{
  'a', 'after', 'against', 'all', 'already', 'although', 'always', 'an', 'and',
  'another', 'any', 'as', 'at', 'back', 'because', 'before', 'behind', 'being',
  'below', 'beside', 'better', 'between', 'both', 'but', 'by', 'can', 'could',
  'did', 'do', 'does', 'down', 'during', 'each', 'either', 'else', 'even',
  'every', 'everyone', 'everything', 'except', 'far', 'few', 'finally', 'first',
  'for', 'from', 'further', 'good', 'had', 'has', 'have', 'having', 'he', 'her',
  'here', 'hers', 'herself', 'him', 'himself', 'his', 'how', 'however', 'if',
  'in', 'indeed', 'inside', 'instead', 'into', 'is', 'it', 'its', 'just',
  'last', 'later', 'left', 'less', 'let', 'like', 'little', 'long', 'many',
  'may', 'me', 'meanwhile', 'might', 'mine', 'more', 'most', 'much', 'must',
  'my', 'myself', 'near', 'never', 'next', 'no', 'none', 'nor', 'not',
  'nothing', 'now', 'of', 'off', 'on', 'once', 'one', 'only', 'or', 'other',
  'others', 'our', 'ours', 'out', 'outside', 'over', 'perhaps', 'right',
  'said', 'same', 'she', 'should', 'since', 'so', 'some', 'someone',
  'something', 'soon', 'still', 'such', 'suddenly', 'than', 'that', 'the',
  'their', 'theirs', 'them', 'themselves', 'then', 'there', 'these', 'they',
  'thing', 'this', 'those', 'though', 'through', 'thus', 'to', 'together',
  'too', 'toward', 'under', 'until', 'up', 'upon', 'us', 'very', 'was', 'we',
  'well', 'were', 'what', 'when', 'where', 'whether', 'which', 'while', 'who',
  'whom', 'whose', 'why', 'will', 'with', 'within', 'without', 'would', 'yes',
  'yet', 'you', 'your', 'yours', 'yourself',
};

class Rewrite {
  const Rewrite({
    required this.from,
    required this.to,
    required this.forms,
    this.expect = '',
  });

  final String from;
  final String to;
  final List<String> forms;
  final String expect;
}

class GlossaryTools {
  GlossaryTools._();

  static String toText(Glossary glossary) {
    final List<GlossaryTerm> terms = glossary.terms.values.toList()
      ..sort((GlossaryTerm a, GlossaryTerm b) =>
          a.en.toLowerCase().compareTo(b.en.toLowerCase()));

    final StringBuffer out = StringBuffer();
    out.writeln('# NVT glossary');
    out.writeln('# chinese<TAB>english<TAB>category<TAB>aliases<TAB>wrong forms');
    out.writeln('# comma separated inside the last two columns');
    out.writeln('# lines starting with # are ignored on import');
    for (final GlossaryTerm t in terms) {
      out.writeln('${t.zh}\t${t.en}\t${t.category}\t'
          '${t.aliases.join(',')}\t${t.badForms.join(',')}');
    }
    return out.toString();
  }

  static Future<String> export(BookMeta meta, Glossary glossary) async {
    if (glossary.terms.isEmpty) {
      throw Exception('The glossary is empty.');
    }
    final String name = '${sanitizeFileName(meta.title)}_glossary_${stamp()}.txt';
    return Native.saveDownload(name, toText(glossary));
  }

  static List<String> _splitList(String value) => value
      .split(RegExp(r'[,\uFF0C]'))
      .map((String s) => s.trim())
      .where((String s) => s.isNotEmpty)
      .toList();

  static List<GlossaryTerm> parse(String text) {
    final List<GlossaryTerm> out = <GlossaryTerm>[];
    for (final String rawLine in text.split('\n')) {
      final String line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;

      String zh = '';
      String en = '';
      String category = 'other';
      List<String> aliases = <String>[];
      List<String> badForms = <String>[];

      if (line.contains('\t')) {
        final List<String> parts = line.split('\t');
        zh = parts[0].trim();
        if (parts.length > 1) en = parts[1].trim();
        if (parts.length > 2 && parts[2].trim().isNotEmpty) {
          category = parts[2].trim().toLowerCase();
        }
        if (parts.length > 3) aliases = _splitList(parts[3]);
        if (parts.length > 4) badForms = _splitList(parts[4]);
      } else {
        final int eq = line.indexOf('=');
        if (eq <= 0) continue;
        zh = line.substring(0, eq).trim();
        String rest = line.substring(eq + 1).trim();
        final int bar = rest.indexOf('|');
        if (bar >= 0) {
          category = rest.substring(bar + 1).trim().toLowerCase();
          rest = rest.substring(0, bar).trim();
        }
        en = rest;
      }

      if (zh.isEmpty || en.isEmpty) continue;
      if (!RegExp(r'[\u4E00-\u9FFF]').hasMatch(zh)) continue;
      if (zh.length > 24 || en.length > 80) continue;
      out.add(GlossaryTerm(
        zh: zh,
        en: en,
        category: category,
        aliases: aliases,
        badForms: badForms,
      ));
    }
    return out;
  }

  static Future<List<GlossaryTerm>> readFile(String path) async {
    final Uint8List bytes = await File(path).readAsBytes();
    if (bytes.isEmpty) throw Exception('That file is empty.');
    final String text = await decodeAuto(bytes);
    final List<GlossaryTerm> parsed = parse(text);
    if (parsed.isEmpty) {
      throw Exception('No glossary entries were found in that file.');
    }
    return parsed;
  }

  static (int, int) merge(
    Glossary glossary,
    List<GlossaryTerm> incoming, {
    required bool overwrite,
  }) {
    int added = 0;
    int updated = 0;
    for (final GlossaryTerm t in incoming) {
      final GlossaryTerm? existing = glossary.terms[t.zh];
      if (existing == null) {
        if (!overwrite && glossary.knows(t.zh)) continue;
        glossary.terms[t.zh] = t;
        added++;
        continue;
      }
      if (!overwrite) continue;
      existing.en = t.en;
      existing.category = t.category;
      for (final String a in t.aliases) {
        if (!existing.aliases.contains(a)) existing.aliases.add(a);
      }
      for (final String b in t.badForms) {
        if (!existing.badForms.contains(b)) existing.badForms.add(b);
      }
      updated++;
    }
    return (added, updated);
  }

  static RegExp wordPattern(String value) {
    final String escaped = RegExp.escape(value);
    final String head = RegExp(r'^\w').hasMatch(value) ? r'\b' : '';
    final String tail = RegExp(r'\w$').hasMatch(value) ? r'\b' : '';
    return RegExp('$head$escaped$tail');
  }

  static String _undoMarker(String bookId) => pjoin(AppDirs.undoDir(bookId), 'undo.json');
  static String _undoGlossary(String bookId) => pjoin(AppDirs.undoDir(bookId), 'g.json');

  static Future<bool> hasUndo(String bookId) => File(_undoMarker(bookId)).exists();

  static Future<String> undoLabel(String bookId) async {
    final Map<String, dynamic>? raw = await jsonRead(_undoMarker(bookId));
    return (raw?['label'] as String?) ?? '';
  }

  static Future<void> clearUndo(String bookId) => deleteDirIfExists(AppDirs.undoDir(bookId));

  static Future<void> beginUndo(String bookId, String label, Glossary current) async {
    await clearUndo(bookId);
    await ensureDir(AppDirs.undoDir(bookId));
    await jsonWrite(_undoGlossary(bookId), current.toJson());
    await jsonWrite(_undoMarker(bookId), <String, dynamic>{
      'label': label,
      'at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  static Future<Glossary?> readUndoGlossary(String bookId) async {
    final Map<String, dynamic>? raw = await jsonRead(_undoGlossary(bookId));
    return raw == null ? null : Glossary.fromJson(raw);
  }

  static Future<int> undo(String bookId) async {
    if (!await hasUndo(bookId)) return 0;
    final Directory dir = Directory(AppDirs.undoDir(bookId));
    final List<File> chunks = <File>[];
    File? glossaryCopy;
    await for (final FileSystemEntity entry in dir.list()) {
      if (entry is! File) continue;
      final String name = entry.path.split('/').last;
      if (name == 'g.json') {
        glossaryCopy = entry;
      } else if (name.startsWith('t_') && name.endsWith('.txt')) {
        chunks.add(entry);
      }
    }
    for (final File backup in chunks) {
      final String name = backup.path.split('/').last;
      await writeTextAtomic(pjoin(AppDirs.trDir(bookId), name), await backup.readAsString());
    }
    if (glossaryCopy != null) {
      await writeTextAtomic(AppDirs.glossaryFile(bookId), await glossaryCopy.readAsString());
    }
    await clearUndo(bookId);
    return chunks.length;
  }

  static Future<int> rewrite({
    required BookMeta meta,
    required JobState state,
    required List<Rewrite> edits,
    required Future<String> Function(int chapter) readChapter,
    Glossary? glossary,
    void Function(String)? progress,
  }) async {
    final List<Rewrite> active = edits
        .where((Rewrite e) =>
            e.from.isNotEmpty && e.to.isNotEmpty && e.from != e.to && e.forms.isNotEmpty)
        .toList();
    if (active.isEmpty) return 0;
    final List<RegExp> patterns =
        active.map((Rewrite e) => wordPattern(e.from)).toList();
    final List<RegExp?> expects = active
        .map((Rewrite e) => e.expect.isEmpty ? null : wordPattern(e.expect))
        .toList();

    final String bookId = meta.id;
    if (!await hasUndo(bookId)) {
      throw StateError('beginUndo must be called before rewrite');
    }

    int changed = 0;
    int seen = 0;
    for (int chapter = 0; chapter < meta.chapterCount; chapter++) {
      final ChapterPlan? plan = state.chapters[chapter];
      if (plan == null || plan.doneCount == 0) continue;
      String? source;

      for (int chunk = 0; chunk < plan.chunkCount; chunk++) {
        if (!plan.done[chunk]) continue;
        seen++;
        if (progress != null && seen % 25 == 0) {
          progress('Checked $seen chunks, updated $changed…');
          await Future<void>.delayed(Duration.zero);
        }

        final String path = AppDirs.chunkFile(bookId, chapter, chunk);
        final String original = await readTextFile(path);
        if (original.isEmpty) continue;
        if (!active.any((Rewrite e) => original.contains(e.from))) continue;

        source ??= await readChapter(chapter);
        if (chunk + 1 >= plan.cuts.length) continue;
        final int start = plan.cuts[chunk];
        final int end = plan.cuts[chunk + 1];
        if (start < 0 || end > source.length || end <= start) continue;
        final String slice = source.substring(start, end);

        String text = original;
        for (int i = 0; i < active.length; i++) {
          final Rewrite e = active[i];
          if (!e.forms.any((String f) => f.isNotEmpty && slice.contains(f))) continue;
          final RegExp? expect = expects[i];
          if (expect != null && expect.hasMatch(original)) continue;
          if (glossary != null && _ownedElsewhere(glossary, e.from, e.forms, slice)) continue;
          text = text.replaceAll(patterns[i], e.to);
        }
        if (text == original) continue;

        final File backup = File(pjoin(AppDirs.undoDir(bookId), chapterChunkName(chapter, chunk)));
        if (!await backup.exists()) {
          await writeTextAtomic(backup.path, original);
        }
        await writeTextAtomic(path, text);
        changed++;
      }
    }
    return changed;
  }

  static bool safeSubstitution(String bad, String good) {
    if (bad.isEmpty || good.isEmpty || bad == good) return false;
    if (bad.length < 3) return false;

    if (good.contains(bad) || bad.contains(good)) return false;
    return true;
  }

  static bool _ownedElsewhere(
    Glossary glossary,
    String english,
    List<String> forms,
    String source,
  ) {
    final List<String> own = forms.where((String f) => f.isNotEmpty).toList()
      ..sort((String a, String b) => b.length.compareTo(a.length));
    String rest = source;
    for (final String f in own) {
      rest = rest.replaceAll(f, '\u0000');
    }
    for (final GlossaryTerm other in glossary.terms.values) {
      if (other.en != english) continue;
      if (forms.contains(other.zh)) continue;
      if (other.appearsIn(rest)) return true;
    }
    return false;
  }

  static String autoCorrect(String text, Glossary glossary, String source) {
    if (text.isEmpty) return text;
    String out = text;
    for (final GlossaryTerm t in glossary.terms.values) {
      if (t.badForms.isEmpty) continue;
      if (!t.appearsIn(source)) continue;
      for (final String bad in t.badForms) {
        if (!safeSubstitution(bad, t.en)) continue;
        if (!out.contains(bad)) continue;
        if (_ownedElsewhere(glossary, bad, t.forms, source)) continue;
        out = out.replaceAll(wordPattern(bad), t.en);
      }
    }
    return out;
  }

  static List<String> extractCandidates(String text) {
    final Set<String> out = <String>{};
    for (final Match m in _capitalRun.allMatches(text)) {
      final String raw = m.group(0)!.trim();
      if (raw.length < 3) continue;
      final List<String> words = raw.split(RegExp(r'\s+'));
      int start = 0;
      while (start < words.length &&
          _sentenceStarters.contains(words[start].toLowerCase())) {
        start++;
      }
      if (start >= words.length) continue;
      final String cleaned = words.sublist(start).join(' ');
      if (cleaned.length < 3) continue;
      if (_sentenceStarters.contains(cleaned.toLowerCase())) continue;
      out.add(cleaned);
      if (out.length >= 60) break;
    }
    return out.toList();
  }

  static List<GlossaryIssue> quickCheck(Glossary glossary) {
    final List<GlossaryIssue> out = <GlossaryIssue>[];

    final Map<String, List<GlossaryTerm>> byShape = <String, List<GlossaryTerm>>{};
    final Map<String, List<GlossaryTerm>> byExact = <String, List<GlossaryTerm>>{};
    for (final GlossaryTerm t in glossary.terms.values) {
      final String shape = t.en.toLowerCase().replaceAll(RegExp("[\\s\\-'\u2019.]"), '');
      byShape.putIfAbsent(shape, () => <GlossaryTerm>[]).add(t);
      byExact.putIfAbsent(t.en, () => <GlossaryTerm>[]).add(t);
    }

    byShape.forEach((String shape, List<GlossaryTerm> group) {
      if (group.length < 2) return;
      final Set<String> spellings = group.map((GlossaryTerm t) => t.en).toSet();
      if (spellings.length < 2) return;
      out.add(GlossaryIssue(
        kind: 'similar',
        title: spellings.join('  /  '),
        detail: 'Same name spelled more than one way, for '
            '${group.map((GlossaryTerm t) => t.zh).join(', ')}. '
            'Pick one spelling and merge the rest.',
      ));
    });

    byExact.forEach((String en, List<GlossaryTerm> group) {
      if (group.length < 2) return;
      out.add(GlossaryIssue(
        kind: 'shared',
        title: en,
        detail: '${group.map((GlossaryTerm t) => t.zh).join(', ')} all translate '
            'to the same English. If they are the same character, merge them so '
            'the model treats them as one.',
      ));
    });

    return out;
  }

  static Future<List<GlossaryIssue>> deepScan({
    required BookMeta meta,
    required JobState state,
    required Glossary glossary,
    required Future<String> Function(int chapter) readChapter,
    void Function(String)? progress,
    bool Function()? cancelled,
    int maxIssues = 300,
  }) async {
    final List<GlossaryIssue> out = <GlossaryIssue>[];
    if (glossary.terms.isEmpty) return out;

    final List<GlossaryTerm> terms = glossary.terms.values.toList();
    final Map<String, int> missCount = <String, int>{};
    final Map<String, int> firstChapter = <String, int>{};
    final Map<String, Map<String, int>> missCandidates = <String, Map<String, int>>{};
    final Map<String, int> globalCandidates = <String, int>{};

    int scanned = 0;
    for (int chapter = 0; chapter < meta.chapterCount; chapter++) {
      if (cancelled != null && cancelled()) break;
      final ChapterPlan? plan = state.chapters[chapter];
      if (plan == null || plan.doneCount == 0) continue;

      final String source = await readChapter(chapter);
      if (source.isEmpty) continue;

      for (int chunk = 0; chunk < plan.chunkCount; chunk++) {
        if (!plan.done[chunk]) continue;
        if (chunk + 1 >= plan.cuts.length) continue;

        final int start = plan.cuts[chunk];
        final int end = plan.cuts[chunk + 1];
        if (end <= start || start < 0 || end > source.length) continue;
        final String slice = source.substring(start, end);
        final String translated =
            await readTextFile(AppDirs.chunkFile(meta.id, chapter, chunk));
        if (translated.trim().isEmpty) continue;

        final List<String> candidates = extractCandidates(translated);
        for (final String c in candidates) {
          globalCandidates[c] = (globalCandidates[c] ?? 0) + 1;
        }

        for (final GlossaryTerm t in terms) {
          if (!t.appearsIn(slice)) continue;
          if (translated.contains(t.en)) continue;
          missCount[t.zh] = (missCount[t.zh] ?? 0) + 1;
          firstChapter[t.zh] ??= chapter;
          final Map<String, int> bucket =
              missCandidates.putIfAbsent(t.zh, () => <String, int>{});
          for (final String c in candidates) {
            bucket[c] = (bucket[c] ?? 0) + 1;
          }
        }

        scanned++;
        if (progress != null && scanned % 20 == 0) {
          progress('Scanned $scanned chunks…');
          await Future<void>.delayed(Duration.zero);
        }
      }
    }

    final Set<String> known = <String>{
      for (final GlossaryTerm t in terms) t.en.toLowerCase(),
    };

    final List<String> keys = missCount.keys.toList()
      ..sort((String a, String b) => (missCount[b] ?? 0).compareTo(missCount[a] ?? 0));

    for (final String zh in keys) {
      if (out.length >= maxIssues) break;
      final GlossaryTerm? t = glossary.terms[zh];
      if (t == null) continue;
      final int count = missCount[zh] ?? 0;

      final List<TermVariant> variants = <TermVariant>[];
      final Map<String, int> bucket = missCandidates[zh] ?? <String, int>{};
      bucket.forEach((String candidate, int inMisses) {
        if (known.contains(candidate.toLowerCase())) return;
        if (!safeSubstitution(candidate, t.en)) return;
        final int global = globalCandidates[candidate] ?? inMisses;
        final TermVariant v =
            TermVariant(text: candidate, inMisses: inMisses, global: global);
        if (v.inMisses < 2 && count > 2) return;
        if (v.exclusivity < 0.5) return;
        variants.add(v);
      });
      variants.sort((TermVariant a, TermVariant b) => b.score.compareTo(a.score));
      final List<TermVariant> top =
          variants.length > 3 ? variants.sublist(0, 3) : variants;

      out.add(GlossaryIssue(
        kind: 'missing',
        title: '$zh  →  ${t.en}',
        detail: top.isEmpty
            ? 'Expected in $count translated '
                '${count == 1 ? 'chunk' : 'chunks'} but not found. No clear '
                'replacement stood out, so it may just be phrased around.'
            : 'Expected in $count translated '
                '${count == 1 ? 'chunk' : 'chunks'}. '
                'Most likely written as "${top.first.text}".',
        zh: zh,
        en: t.en,
        chapter: firstChapter[zh] ?? -1,
        variants: top,
      ));
    }
    return out;
  }
}
