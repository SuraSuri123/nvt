import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../core/native.dart';
import '../core/textproc.dart';
import '../core/util.dart';
import '../models.dart';

class LibraryService extends ChangeNotifier {
  LibraryService._();

  static final LibraryService i = LibraryService._();

  final List<BookMeta> books = <BookMeta>[];

  final Map<String, String> _chapterCache = <String, String>{};
  final List<String> _cacheOrder = <String>[];
  // Each translation lane holds a different chapter, and the reader prefetches
  // its neighbours, so a four entry cache would thrash once lanes are in use.
  static const int _cacheLimit = 8;

  Future<void> init() async {
    books.clear();
    await ensureDir(AppDirs.books);
    final Directory dir = Directory(AppDirs.books);
    final List<FileSystemEntity> entries = await dir.list().toList();
    for (final FileSystemEntity entry in entries) {
      if (entry is! Directory) continue;
      final String id = entry.path.split('/').last;
      final Map<String, dynamic>? raw = await jsonRead(AppDirs.metaFile(id));
      if (raw == null) continue;
      final BookMeta meta = BookMeta.fromJson(raw);
      if (meta.id.isEmpty) continue;
      books.add(meta);
    }
    _sort();
    notifyListeners();
  }

  void _sort() {
    books.sort((BookMeta a, BookMeta b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
  }

  BookMeta? byId(String id) {
    for (final BookMeta b in books) {
      if (b.id == id) return b;
    }
    return null;
  }

  Future<void> saveMeta(BookMeta meta) async {
    await jsonWrite(AppDirs.metaFile(meta.id), meta.toJson());
  }

  Future<void> markOpened(BookMeta meta) async {
    meta.lastOpenedAt = DateTime.now().millisecondsSinceEpoch;
    _sort();
    await saveMeta(meta);
    notifyListeners();
  }

  // ------------------------------------------------------------------ import

  /// Imports a picked file. [progress] receives short status lines.
  Future<BookMeta> importFile(PickedFile picked, void Function(String) progress) async {
    final String id = 'b${DateTime.now().millisecondsSinceEpoch}';
    final BookFormat format = formatFromName(picked.name);
    final String baseTitle = _titleFromFileName(picked.name);

    await ensureDir(AppDirs.bookDir(id));
    await ensureDir(AppDirs.chaptersDir(id));

    try {
      BookMeta meta;
      switch (format) {
        case BookFormat.pdf:
          progress('Preparing PDF…');
          meta = await _importPdf(id, picked, baseTitle);
          break;
        case BookFormat.epub:
          progress('Reading EPUB…');
          meta = await _importEpub(id, picked, baseTitle, progress);
          break;
        case BookFormat.txt:
        case BookFormat.md:
          progress('Reading text…');
          meta = await _importText(id, picked, baseTitle, format, progress);
          break;
      }

      await saveMeta(meta);
      books.add(meta);
      _sort();
      notifyListeners();

      if (format != BookFormat.pdf) {
        await deleteFileIfExists(picked.path);
      }
      return meta;
    } catch (_) {
      await deleteDirIfExists(AppDirs.bookDir(id));
      rethrow;
    }
  }

  String _titleFromFileName(String name) {
    String out = name;
    final int dot = out.lastIndexOf('.');
    if (dot > 0) out = out.substring(0, dot);
    out = out.replaceAll('_', ' ').trim();
    if (out.isEmpty) out = 'Untitled';
    return out;
  }

  Future<BookMeta> _importPdf(String id, PickedFile picked, String title) async {
    final File source = File(picked.path);
    await source.copy(AppDirs.pdfFile(id));
    await deleteFileIfExists(picked.path);
    int pages = 0;
    try {
      pages = await Native.pdfOpen(AppDirs.pdfFile(id));
      await Native.pdfClose();
    } catch (_) {
      pages = 0;
    }
    if (pages <= 0) {
      throw Exception('This PDF could not be opened.');
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    return BookMeta(
      id: id,
      title: title,
      author: '',
      format: BookFormat.pdf,
      addedAt: now,
      lastOpenedAt: now,
      chapterTitles: <String>[],
      chapterLens: <int>[],
      pdfPages: pages,
      lastChapter: 0,
      lastOffset: 0,
      lastPdfPage: 0,
      bookmarks: <Bookmark>[],
    );
  }

  Future<BookMeta> _importText(
    String id,
    PickedFile picked,
    String title,
    BookFormat format,
    void Function(String) progress,
  ) async {
    final Uint8List bytes = await File(picked.path).readAsBytes();
    if (bytes.isEmpty) throw Exception('The file is empty.');
    progress('Detecting encoding…');
    final String text = await decodeAuto(bytes);
    if (text.trim().isEmpty) throw Exception('No readable text was found.');

    progress('Splitting chapters…');
    final List<(String, String)> chapters = await Isolate.run(
      () => splitChaptersImpl(
        SplitInput(text, format == BookFormat.md, 'Part'),
      ),
    );
    if (chapters.isEmpty) throw Exception('No readable text was found.');

    return _writeChapters(id, title, '', format, chapters, progress);
  }

  Future<BookMeta> _writeChapters(
    String id,
    String title,
    String author,
    BookFormat format,
    List<(String, String)> chapters,
    void Function(String) progress,
  ) async {
    final List<String> titles = <String>[];
    final List<int> lens = <int>[];
    for (int index = 0; index < chapters.length; index++) {
      final (String, String) pair = chapters[index];
      await writeTextAtomic(AppDirs.chapterFile(id, index), pair.$2);
      titles.add(pair.$1);
      lens.add(pair.$2.length);
      if (index % 25 == 0) {
        progress('Saving chapter ${index + 1} of ${chapters.length}…');
      }
    }
    final int now = DateTime.now().millisecondsSinceEpoch;
    return BookMeta(
      id: id,
      title: title,
      author: author,
      format: format,
      addedAt: now,
      lastOpenedAt: now,
      chapterTitles: titles,
      chapterLens: lens,
      pdfPages: 0,
      lastChapter: 0,
      lastOffset: 0,
      lastPdfPage: 0,
      bookmarks: <Bookmark>[],
    );
  }

  Future<BookMeta> _importEpub(
    String id,
    PickedFile picked,
    String fallbackTitle,
    void Function(String) progress,
  ) async {
    final String path = picked.path;
    final List<String> entries = await Native.zipList(path);
    if (entries.isEmpty) throw Exception('This EPUB appears to be empty.');

    // 1. container.xml points at the OPF package file.
    String opfPath = '';
    if (entries.contains('META-INF/container.xml')) {
      final String container =
          utf8.decode(await Native.zipRead(path, 'META-INF/container.xml'), allowMalformed: true);
      for (final String tag in tagsNamed(container, 'rootfile')) {
        final String? full = attrOf(tag, 'full-path');
        if (full != null && full.isNotEmpty) {
          opfPath = full;
          break;
        }
      }
    }
    if (opfPath.isEmpty) {
      for (final String e in entries) {
        if (e.toLowerCase().endsWith('.opf')) {
          opfPath = e;
          break;
        }
      }
    }
    if (opfPath.isEmpty) throw Exception('This EPUB has no package file.');

    final String opf =
        utf8.decode(await Native.zipRead(path, opfPath), allowMalformed: true);

    String title = fallbackTitle;
    final RegExp titleRe = RegExp(r'<\s*dc:title[^>]*>([\s\S]*?)<\s*/\s*dc:title\s*>',
        caseSensitive: false);
    final Match? titleMatch = titleRe.firstMatch(opf);
    if (titleMatch != null) {
      final String value = decodeEntities(titleMatch.group(1)!.replaceAll(RegExp(r'<[^>]*>'), '')).trim();
      if (value.isNotEmpty) title = value;
    }
    String author = '';
    final RegExp authorRe = RegExp(r'<\s*dc:creator[^>]*>([\s\S]*?)<\s*/\s*dc:creator\s*>',
        caseSensitive: false);
    final Match? authorMatch = authorRe.firstMatch(opf);
    if (authorMatch != null) {
      author = decodeEntities(authorMatch.group(1)!.replaceAll(RegExp(r'<[^>]*>'), '')).trim();
    }

    // 2. manifest: id -> href
    final Map<String, String> manifest = <String, String>{};
    for (final String tag in tagsNamed(opf, 'item')) {
      final String? itemId = attrOf(tag, 'id');
      final String? href = attrOf(tag, 'href');
      if (itemId == null || href == null) continue;
      manifest[itemId] = resolveHref(opfPath, href);
    }

    // 3. spine: reading order
    final List<String> spine = <String>[];
    final RegExp spineRe = RegExp(r'<\s*spine[^>]*>([\s\S]*?)<\s*/\s*spine\s*>',
        caseSensitive: false);
    final Match? spineMatch = spineRe.firstMatch(opf);
    final String spineBody = spineMatch != null ? spineMatch.group(1)! : opf;
    for (final String tag in tagsNamed(spineBody, 'itemref')) {
      final String? idref = attrOf(tag, 'idref');
      if (idref == null) continue;
      final String? href = manifest[idref];
      if (href == null) continue;
      spine.add(href);
    }
    if (spine.isEmpty) {
      for (final String href in manifest.values) {
        final String lower = href.toLowerCase();
        if (lower.endsWith('.xhtml') || lower.endsWith('.html') || lower.endsWith('.htm')) {
          spine.add(href);
        }
      }
      spine.sort();
    }
    if (spine.isEmpty) throw Exception('This EPUB has no readable sections.');

    // 4. titles from the navigation document, when present.
    final Map<String, String> navTitles = await _epubNavTitles(path, entries, manifest, opfPath);

    final List<(String, String)> chapters = <(String, String)>[];
    for (int index = 0; index < spine.length; index++) {
      final String href = spine[index];
      if (!entries.contains(href)) continue;
      if (index % 10 == 0) {
        progress('Reading section ${index + 1} of ${spine.length}…');
      }
      String html;
      try {
        html = utf8.decode(await Native.zipRead(path, href), allowMalformed: true);
      } catch (_) {
        continue;
      }
      final String body = htmlToText(html);
      if (body.trim().length < 8) continue;
      String chapterTitle = navTitles[href] ?? '';
      if (chapterTitle.isEmpty) {
        final RegExp h = RegExp(r'<\s*h[1-3][^>]*>([\s\S]*?)<\s*/\s*h[1-3]\s*>',
            caseSensitive: false);
        final Match? hm = h.firstMatch(html);
        if (hm != null) {
          chapterTitle = decodeEntities(hm.group(1)!.replaceAll(RegExp(r'<[^>]*>'), '')).trim();
        }
      }
      if (chapterTitle.isEmpty) {
        chapterTitle = body.split('\n').first.trim();
      }
      if (chapterTitle.isEmpty) chapterTitle = 'Section ${chapters.length + 1}';
      if (chapterTitle.length > 60) chapterTitle = chapterTitle.substring(0, 60);
      chapters.add((chapterTitle, body));
    }

    if (chapters.isEmpty) throw Exception('No readable text was found in this EPUB.');
    return _writeChapters(id, title, author, BookFormat.epub, chapters, progress);
  }

  Future<Map<String, String>> _epubNavTitles(
    String path,
    List<String> entries,
    Map<String, String> manifest,
    String opfPath,
  ) async {
    final Map<String, String> out = <String, String>{};
    String ncxPath = '';
    String navPath = '';
    for (final String href in manifest.values) {
      final String lower = href.toLowerCase();
      if (lower.endsWith('.ncx')) ncxPath = href;
      if (lower.endsWith('nav.xhtml') || lower.endsWith('toc.xhtml')) navPath = href;
    }

    if (ncxPath.isNotEmpty && entries.contains(ncxPath)) {
      try {
        final String ncx =
            utf8.decode(await Native.zipRead(path, ncxPath), allowMalformed: true);
        final RegExp point = RegExp(
            r'<\s*navPoint[^>]*>([\s\S]*?)<\s*/\s*navPoint\s*>',
            caseSensitive: false);
        for (final Match m in point.allMatches(ncx)) {
          final String body = m.group(1)!;
          final RegExp label = RegExp(r'<\s*text\s*>([\s\S]*?)<\s*/\s*text\s*>',
              caseSensitive: false);
          final Match? lm = label.firstMatch(body);
          final List<String> contents = tagsNamed(body, 'content');
          if (lm == null || contents.isEmpty) continue;
          final String? src = attrOf(contents.first, 'src');
          if (src == null) continue;
          final String key = resolveHref(ncxPath, src);
          final String text = decodeEntities(lm.group(1)!.trim());
          if (text.isNotEmpty && !out.containsKey(key)) out[key] = text;
        }
      } catch (_) {
        // Ignore a broken table of contents.
      }
    }

    if (out.isEmpty && navPath.isNotEmpty && entries.contains(navPath)) {
      try {
        final String nav =
            utf8.decode(await Native.zipRead(path, navPath), allowMalformed: true);
        final RegExp anchor = RegExp(r'<\s*a\b([^>]*)>([\s\S]*?)<\s*/\s*a\s*>',
            caseSensitive: false);
        for (final Match m in anchor.allMatches(nav)) {
          final String? href = attrOf('<a ${m.group(1)!}>', 'href');
          if (href == null) continue;
          final String key = resolveHref(navPath, href);
          final String text =
              decodeEntities(m.group(2)!.replaceAll(RegExp(r'<[^>]*>'), '')).trim();
          if (text.isNotEmpty && !out.containsKey(key)) out[key] = text;
        }
      } catch (_) {
        // Ignore.
      }
    }
    return out;
  }

  // ------------------------------------------------------------------ delete

  Future<void> delete(BookMeta meta) async {
    await deleteDirIfExists(AppDirs.bookDir(meta.id));
    books.removeWhere((BookMeta b) => b.id == meta.id);
    _chapterCache.removeWhere((String key, String value) => key.startsWith('${meta.id}|'));
    _cacheOrder.removeWhere((String key) => key.startsWith('${meta.id}|'));
    _trFractionCache.remove(meta.id);
    notifyListeners();
  }

  // ------------------------------------------------------------------ reading

  Future<String> readChapter(String bookId, int index) async {
    final String key = '$bookId|$index';
    final String? cached = _chapterCache[key];
    if (cached != null) {
      _cacheOrder.remove(key);
      _cacheOrder.add(key);
      return cached;
    }
    final String text = await readTextFile(AppDirs.chapterFile(bookId, index));
    _chapterCache[key] = text;
    _cacheOrder.add(key);
    while (_cacheOrder.length > _cacheLimit) {
      final String oldest = _cacheOrder.removeAt(0);
      _chapterCache.remove(oldest);
    }
    return text;
  }

  final Map<String, double> _trFractionCache = <String, double>{};
  final Map<String, JobState> _trStateCache = <String, JobState>{};
  final Map<String, String> _trTextCache = <String, String>{};
  final List<String> _trTextOrder = <String>[];

  void invalidateTranslatedFraction(String bookId) {
    _trFractionCache.remove(bookId);
    _trStateCache.remove(bookId);
    final String prefix = '$bookId|';
    _trTextCache.removeWhere((String k, String v) => k.startsWith(prefix));
    _trTextOrder.removeWhere((String k) => k.startsWith(prefix));
  }

  /// The saved job state for a book, parsed once and kept.
  Future<JobState?> _trState(String bookId) async {
    final JobState? hit = _trStateCache[bookId];
    if (hit != null) return hit;
    final Map<String, dynamic>? raw = await jsonRead(AppDirs.trStateFile(bookId));
    if (raw == null) return null;
    final JobState state = JobState.fromJson(raw, 2000);
    _trStateCache[bookId] = state;
    return state;
  }

  /// The English text of one chapter, built from the chunks already finished.
  /// Empty when that chapter has not been translated at all.
  Future<String> readTranslatedChapter(String bookId, int chapter) async {
    final String key = '$bookId|$chapter';
    final String? hit = _trTextCache[key];
    if (hit != null) {
      _trTextOrder.remove(key);
      _trTextOrder.add(key);
      return hit;
    }

    final JobState? state = await _trState(bookId);
    final ChapterPlan? plan = state?.chapters[chapter];
    String out = '';
    if (plan != null) {
      final StringBuffer buffer = StringBuffer();
      for (int chunk = 0; chunk < plan.chunkCount; chunk++) {
        if (!plan.done[chunk]) continue;
        final String text = await readTextFile(AppDirs.chunkFile(bookId, chapter, chunk));
        if (text.trim().isEmpty) continue;
        buffer.write(text.trim());
        buffer.write('\n\n');
      }
      out = buffer.toString().trimRight();
    }

    _trTextCache[key] = out;
    _trTextOrder.add(key);
    while (_trTextOrder.length > _cacheLimit) {
      _trTextCache.remove(_trTextOrder.removeAt(0));
    }
    return out;
  }

  /// Fraction of the book that has a saved translation, 0 when none.
  /// Cached: reading and parsing state.json for a thousand chapter book is far
  /// too slow to do while a list is scrolling.
  Future<double> translatedFraction(BookMeta meta) async {
    final double? hit = _trFractionCache[meta.id];
    if (hit != null) return hit;
    final double value = await _readTranslatedFraction(meta);
    _trFractionCache[meta.id] = value;
    return value;
  }

  Future<double> _readTranslatedFraction(BookMeta meta) async {
    if (meta.format == BookFormat.pdf) return 0;
    final Map<String, dynamic>? raw = await jsonRead(AppDirs.trStateFile(meta.id));
    if (raw == null) return 0;
    final JobState state = JobState.fromJson(raw, 2000);
    final int total = meta.totalChars;
    if (total <= 0) return 0;
    return (state.doneCharsAll / total).clamp(0.0, 1.0).toDouble();
  }
}
