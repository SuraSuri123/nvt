import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/textproc.dart';
import '../core/util.dart';
import '../models.dart';
import 'glossary_tools.dart';
import 'library.dart';
import 'settings.dart';
import 'translate.dart';

class TranslationManager extends ChangeNotifier {
  TranslationManager._();

  static final TranslationManager instance = TranslationManager._();

  static const List<int> _backoffSeconds = <int>[3, 6, 12, 25, 45, 60];
  static const int _maxAttempts = 8;

  String bookId = '';
  BookMeta? book;
  JobState state = JobState.empty(2000);
  Glossary glossary = Glossary.empty();

  bool _loopActive = false;
  bool _pauseRequested = false;
  bool _stopRequested = false;

  String currentInfo = '';
  int currentChapter = 0;
  int currentChunk = 0;
  double _msPerChar = 0;

  int _lastNotify = 0;
  bool _notifyQueued = false;

  void _notifyThrottled() {
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastNotify >= 250) {
      _lastNotify = now;
      notifyListeners();
      return;
    }
    if (_notifyQueued) return;
    _notifyQueued = true;
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      _notifyQueued = false;
      _lastNotify = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();
    });
  }

  TrStatus get status => state.status;
  bool get isRunning => state.status == TrStatus.running;
  bool get busy => _loopActive;

  List<int>? _targetsCache;
  int _totalCharsCache = -1;

  void _invalidateScope() {
    _targetsCache = null;
    _totalCharsCache = -1;
  }

  List<int> get targets =>
      _targetsCache ??= state.targets(book?.chapterCount ?? 0);

  bool get wholeBook => state.selection.isEmpty;

  int get totalChars {
    if (_totalCharsCache >= 0) return _totalCharsCache;
    final BookMeta? meta = book;
    if (meta == null) return 0;
    if (wholeBook) return _totalCharsCache = meta.totalChars;
    int n = 0;
    for (final int c in targets) {
      if (c < meta.chapterLens.length) n += meta.chapterLens[c];
    }
    return _totalCharsCache = n;
  }

  int get charsDone =>
      wholeBook ? state.doneCharsAll : state.doneCharsIn(targets);

  double get fraction {
    final int total = totalChars;
    if (total <= 0) return 0;
    return (charsDone / total).clamp(0.0, 1.0).toDouble();
  }

  int get etaMillis {
    final int left = totalChars - charsDone;
    if (left <= 0 || _msPerChar <= 0) return 0;
    return (left * _msPerChar).round();
  }

  Future<void> setSelection(Set<int> selection) async {
    if (_loopActive) return;
    final int count = book?.chapterCount ?? 0;
    final Set<int> cleaned =
        selection.where((int c) => c >= 0 && c < count).toSet();
    state.selection = cleaned.length == count ? <int>{} : cleaned;
    _invalidateScope();
    if (state.status == TrStatus.done || state.status == TrStatus.error) {
      state.status = TrStatus.idle;
      state.lastError = '';
    }
    _msPerChar = 0;
    await _saveState();
    notifyListeners();
  }

  bool isSelected(int chapter) =>
      state.selection.isEmpty || state.selection.contains(chapter);

  Future<void> settle() async {
    for (int i = 0; i < 100; i++) {
      if (!_loopActive || state.status == TrStatus.running) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<void> _flushWrites() async {
    while (true) {
      final Future<void>? s = _stateWrite;
      final Future<void>? g = _glossaryWrite;
      if (s == null && g == null) return;
      try {
        if (s != null) await s;
        if (g != null) await g;
      } catch (_) {}
    }
  }

  Future<void> load(BookMeta meta) async {
    if (bookId == meta.id && book != null) return;
    if (_loopActive) return;
    _loopActive = true;
    try {
      await ensureDir(AppDirs.trDir(meta.id));
      final Map<String, dynamic>? rawState = await jsonRead(AppDirs.trStateFile(meta.id));
      final Map<String, dynamic>? rawGlossary = await jsonRead(AppDirs.glossaryFile(meta.id));
      final JobState nextState = rawState == null
          ? JobState.empty(SettingsService.i.s.chunkChars)
          : JobState.fromJson(rawState, SettingsService.i.s.chunkChars);
      final Glossary nextGlossary =
          rawGlossary == null ? Glossary.empty() : Glossary.fromJson(rawGlossary);
      await _flushWrites();

      bookId = meta.id;
      book = meta;
      state = nextState;
      glossary = nextGlossary;
      _stateDirty = false;
      _glossaryDirty = false;
      _invalidateScope();
      currentChapter = 0;
      currentChunk = 0;
      currentInfo = '';
      _msPerChar = 0;
    } finally {
      _loopActive = false;
    }
    notifyListeners();
  }

  Future<void>? _stateWrite;
  bool _stateDirty = false;

  Future<void> _saveState() {
    if (bookId.isEmpty) return Future<void>.value();
    LibraryService.i.invalidateTranslatedFraction(bookId);
    _stateDirty = true;
    final Future<void>? running = _stateWrite;
    if (running != null) return running;
    final Completer<void> done = Completer<void>();
    _stateWrite = done.future;
    _drainState(bookId, done);
    return done.future;
  }

  Future<void> _drainState(String id, Completer<void> done) async {
    try {
      while (_stateDirty && bookId == id) {
        _stateDirty = false;
        await jsonWrite(AppDirs.trStateFile(id), state.toJson());
      }
      _stateWrite = null;
      done.complete();
    } catch (e, s) {
      _stateWrite = null;
      done.completeError(e, s);
    }
  }

  Future<void>? _glossaryWrite;
  bool _glossaryDirty = false;

  Future<void> saveGlossary() {
    if (bookId.isEmpty) return Future<void>.value();
    _glossaryDirty = true;
    final Future<void>? running = _glossaryWrite;
    if (running != null) return running;
    final Completer<void> done = Completer<void>();
    _glossaryWrite = done.future;
    _drainGlossary(bookId, done);
    return done.future;
  }

  Future<void> _drainGlossary(String id, Completer<void> done) async {
    try {
      while (_glossaryDirty && bookId == id) {
        _glossaryDirty = false;
        await jsonWrite(AppDirs.glossaryFile(id), glossary.toJson());
      }
      _glossaryWrite = null;
      done.complete();
    } catch (e, s) {
      _glossaryWrite = null;
      done.completeError(e, s);
    }
  }

  void _saveInBackground() {
    _saveState().catchError((Object _) {});
  }

  void _saveGlossaryInBackground() {
    saveGlossary().catchError((Object _) {});
  }

  Future<T?> exclusive<T>(Future<T> Function() task) async {
    if (_loopActive || bookId.isEmpty) return null;
    _loopActive = true;
    notifyListeners();
    try {
      await _flushWrites();
      return await task();
    } finally {
      _loopActive = false;
      notifyListeners();
    }
  }

  Future<int?> undoLastRewrite() {
    return exclusive<int>(() async {
      final String id = bookId;
      if (!await GlossaryTools.hasUndo(id)) return -1;
      final Glossary? snapshot = await GlossaryTools.readUndoGlossary(id);
      if (snapshot == null) {
        throw StateError('The undo backup is missing or damaged, so nothing was changed.');
      }
      final int restored = await GlossaryTools.undo(id);
      glossary = snapshot;
      _glossaryDirty = false;
      LibraryService.i.invalidateTranslatedFraction(id);
      return restored;
    });
  }

  Future<bool> forget(String id) async {
    if (bookId != id) return true;
    if (_loopActive) return false;
    _loopActive = true;
    try {
      await _flushWrites();
      bookId = '';
      book = null;
      state = JobState.empty(SettingsService.i.s.chunkChars);
      glossary = Glossary.empty();
      _stateDirty = false;
      _glossaryDirty = false;
      _invalidateScope();
      currentInfo = '';
      currentChapter = 0;
      currentChunk = 0;
      _msPerChar = 0;
    } finally {
      _loopActive = false;
    }
    notifyListeners();
    return true;
  }

  Future<void> start() async {
    if (_loopActive) return;
    final BookMeta? meta = book;
    if (meta == null) return;
    if (meta.chapterCount == 0) return;

    _loopActive = true;
    _pauseRequested = false;
    _stopRequested = false;
    state.lastError = '';
    state.status = TrStatus.running;
    notifyListeners();

    await GlossaryTools.clearUndo(meta.id);
    if (await GlossaryTools.hasUndo(meta.id)) {
      _loopActive = false;
      state.status = TrStatus.error;
      state.lastError = 'Could not clear the old undo backup, so translation did not '
          'start. Restart the app and try again.';
      notifyListeners();
      return;
    }
    unawaited(_run());
  }

  void pause() {
    if (!_loopActive) return;
    _pauseRequested = true;
    currentInfo = 'Finishing the current chunk…';
    notifyListeners();
  }

  void stop() {
    if (!_loopActive) {
      state.status = TrStatus.idle;
      notifyListeners();
      return;
    }
    _stopRequested = true;
    currentInfo = 'Stopping after the current chunk…';
    notifyListeners();
  }

  Future<bool> reset({bool keepGlossary = true}) async {
    if (_loopActive) return false;
    if (bookId.isEmpty) return false;
    _loopActive = true;
    notifyListeners();
    try {
      await _resetFiles(keepGlossary);
      currentInfo = '';
      currentChapter = 0;
      currentChunk = 0;
      _msPerChar = 0;
    } finally {
      _loopActive = false;
      notifyListeners();
    }
    return true;
  }

  Future<void> _resetFiles(bool keepGlossary) async {
    final String id = bookId;
    await _flushWrites();
    final JobState fresh = JobState.empty(SettingsService.i.s.chunkChars);
    fresh.selection = state.selection;
    await ensureDir(AppDirs.trDir(id));
    await jsonWrite(AppDirs.trStateFile(id), fresh.toJson());
    state = fresh;
    _stateDirty = false;
    _invalidateScope();
    LibraryService.i.invalidateTranslatedFraction(id);

    if (!keepGlossary) {
      final Glossary empty = Glossary.empty();
      await jsonWrite(AppDirs.glossaryFile(id), empty.toJson());
      glossary = empty;
      _glossaryDirty = false;
    }

    await GlossaryTools.clearUndo(id);
    final Directory dir = Directory(AppDirs.trDir(id));
    if (await dir.exists()) {
      await for (final FileSystemEntity entry in dir.list()) {
        if (entry is! File) continue;
        final String name = entry.path.split('/').last;
        final bool chunk = name.startsWith('t_') && name.endsWith('.txt');
        if (!chunk && !name.endsWith('.tmp')) continue;
        try {
          await entry.delete();
        } catch (_) {}
      }
    }
    LibraryService.i.invalidateTranslatedFraction(id);
  }

  Future<void> _run() async {
    _loopActive = true;
    final BookMeta meta = book!;
    final AppSettings app = SettingsService.i.s;

    final List<int> queue = targets;
    int lanes = app.concurrency;
    if (lanes < 1) lanes = 1;
    if (lanes > queue.length) lanes = queue.length;
    if (lanes < 1) lanes = 1;

    int cursor = 0;
    bool failed = false;

    Future<void> worker(int lane) async {
      final Translator translator = Translator.create(app.provider, app.active);

      while (true) {
        if (_shouldStop() || failed) return;
        final int position = cursor++;
        if (position >= queue.length) return;
        final int chapter = queue[position];

        final ChapterPlan plan = await _planFor(chapter, meta, app.chunkChars);
        if (plan.complete) continue;

        final String text = await LibraryService.i.readChapter(meta.id, chapter);
        if (text.isEmpty) continue;

        for (int chunk = 0; chunk < plan.chunkCount; chunk++) {
          if (_shouldStop() || failed) return;
          if (plan.done[chunk]) continue;

          final int start = plan.cuts[chunk];
          final int end = plan.cuts[chunk + 1];
          if (end <= start) {
            plan.done[chunk] = true;
            plan.invalidate();
            state.invalidateProgress();
            continue;
          }
          final String piece = text.substring(start, end);

          currentChapter = chapter;
          currentChunk = chunk;
          currentInfo = lanes > 1
              ? 'Chapter ${chapter + 1} · chunk ${chunk + 1}/${plan.chunkCount} '
                  '· $lanes at once'
              : 'Chapter ${chapter + 1} '
                  '(${position + 1}/${queue.length} selected) '
                  '· chunk ${chunk + 1}/${plan.chunkCount}';
          _notifyThrottled();

          final bool ok = await _translateChunk(
            translator: translator,
            chapter: chapter,
            chunk: chunk,
            piece: piece,
            useGlossary: translator.supportsGlossary,
            contextChars: app.contextChars,
            queue: queue,
          );
          if (!ok) {
            failed = true;
            return;
          }

          plan.done[chunk] = true;
          plan.invalidate();
          state.invalidateProgress();
          state.charsDone = state.doneCharsAll;
          _saveInBackground();
          _notifyThrottled();
        }
      }
    }

    try {
      await Future.wait<void>(
        <Future<void>>[for (int i = 0; i < lanes; i++) worker(i)],
      );

      if (failed) {
      } else if (_stopRequested) {
        state.status = TrStatus.idle;
        currentInfo = 'Stopped. Progress is saved.';
      } else if (_pauseRequested) {
        state.status = TrStatus.paused;
        currentInfo = 'Paused. Progress is saved.';
      } else {
        final bool everything = _allDone(meta);
        state.status = everything ? TrStatus.done : TrStatus.paused;
        currentInfo = everything ? 'Translation complete.' : 'Paused. Progress is saved.';
      }
    } catch (e) {
      state.status = TrStatus.error;
      state.lastError = e.toString();
      currentInfo = '';
    } finally {
      _pauseRequested = false;
      _stopRequested = false;
      try {
        await _saveState();
      } catch (e) {
        state.status = TrStatus.error;
        state.lastError = 'Could not save progress: $e';
      }
      try {
        await saveGlossary();
      } catch (e) {
        state.status = TrStatus.error;
        state.lastError = 'Could not save the glossary: $e';
      }
      _loopActive = false;
      notifyListeners();
    }
  }

  bool _shouldStop() => _pauseRequested || _stopRequested;

  bool _allDone(BookMeta meta) {
    for (final int chapter in state.targets(meta.chapterCount)) {
      final ChapterPlan? plan = state.chapters[chapter];
      if (plan == null || !plan.complete) return false;
    }
    return true;
  }

  Future<ChapterPlan> _planFor(int chapter, BookMeta meta, int chunkChars) async {
    final ChapterPlan? existing = state.chapters[chapter];
    if (existing != null && existing.cuts.length >= 2) return existing;

    final String text = await LibraryService.i.readChapter(meta.id, chapter);
    final List<int> cuts = text.isEmpty ? <int>[0, 0] : computeCuts(text, chunkChars);
    final ChapterPlan plan = ChapterPlan(
      cuts: cuts,
      done: List<bool>.filled(cuts.length - 1, false),
    );
    state.chapters[chapter] = plan;
    state.invalidateProgress();
    await _saveState();
    return plan;
  }

  Future<bool> _translateChunk({
    required Translator translator,
    required int chapter,
    required int chunk,
    required String piece,
    required bool useGlossary,
    required int contextChars,
    required List<int> queue,
  }) async {
    final String previousTail =
        await _previousTail(chapter, chunk, contextChars, queue);

    final _Piece? result = await _translateGuarded(
      translator: translator,
      piece: piece,
      previousTail: previousTail,
      useGlossary: useGlossary,
      contextChars: contextChars,
      depth: 0,
    );
    if (result == null) return false;

    final String text =
        useGlossary ? GlossaryTools.autoCorrect(result.text, glossary, piece) : result.text;
    await writeTextAtomic(AppDirs.chunkFile(bookId, chapter, chunk), text);

    bool glossaryChanged = false;
    for (final GlossaryTerm term in result.terms) {
      if (glossary.addIfNew(term)) glossaryChanged = true;
    }
    if (glossaryChanged) _saveGlossaryInBackground();

    final String key = '$chapter:$chunk';
    if (result.flagged) {
      state.suspect.add(key);
    } else {
      state.suspect.remove(key);
    }
    return true;
  }

  Future<_Piece?> _translateGuarded({
    required Translator translator,
    required String piece,
    required String previousTail,
    required bool useGlossary,
    required int contextChars,
    required int depth,
  }) async {
    final TrOut? out = await _callWithRetry(
      translator: translator,
      piece: piece,
      previousTail: previousTail,
      useGlossary: useGlossary,
    );
    if (out == null) return null;

    final String? problem = out.blocked
        ? 'was blocked by the content filter'
        : out.truncated
            ? 'was cut off at the token limit'
            : checkOutput(piece, out.text);
    if (problem == null) return _Piece(out.text, out.newTerms, false);

    final int maxDepth = out.blocked ? 4 : 2;
    final int minPiece = out.blocked ? 120 : 400;
    if (depth < maxDepth && piece.length >= minPiece) {
      final int mid = _splitPoint(piece);
      if (mid > 0 && mid < piece.length) {
        currentInfo = 'Reply $problem. Retrying as two shorter pieces…';
        notifyListeners();

        final _Piece? first = await _translateGuarded(
          translator: translator,
          piece: piece.substring(0, mid),
          previousTail: previousTail,
          useGlossary: useGlossary,
          contextChars: contextChars,
          depth: depth + 1,
        );
        if (first == null) return null;

        final String tail = contextChars <= 0
            ? ''
            : first.text.length <= contextChars
                ? first.text
                : first.text.substring(safeCut(first.text, first.text.length - contextChars));

        final _Piece? second = await _translateGuarded(
          translator: translator,
          piece: piece.substring(mid),
          previousTail: tail,
          useGlossary: useGlossary,
          contextChars: contextChars,
          depth: depth + 1,
        );
        if (second == null) return null;

        final String joiner = first.text.contains('\n\n') ? '\n\n' : '\n';
        return _Piece(
          '${first.text.trimRight()}$joiner${second.text.trimLeft()}',
          <GlossaryTerm>[...first.terms, ...second.terms],
          first.flagged || second.flagged,
        );
      }
    }

    if (out.blocked || out.text.trim().isEmpty) {
      return _Piece(
        "[Not translated: the provider blocked this passage]\n$piece",
        <GlossaryTerm>[],
        true,
      );
    }

    final bool looped = out.truncated ||
        problem == 'was repeating itself' ||
        problem == 'was far longer than the source';
    final String kept = looped ? collapseRepeats(out.text) : out.text;
    return _Piece(kept.isEmpty ? out.text : kept, <GlossaryTerm>[], true);
  }

  Future<TrOut?> _callWithRetry({
    required Translator translator,
    required String piece,
    required String previousTail,
    required bool useGlossary,
  }) async {
    int attempt = 0;

    while (true) {
      attempt++;
      final int began = DateTime.now().millisecondsSinceEpoch;
      try {
        final List<GlossaryTerm> terms =
            useGlossary ? glossary.matching(piece) : <GlossaryTerm>[];
        final TrOut out = await translator.translate(
          chunk: piece,
          previousTail: previousTail,
          glossary: terms,
        );

        final int elapsed = DateTime.now().millisecondsSinceEpoch - began;
        state.msSpent += elapsed;
        state.tokensIn += out.tokensIn;
        state.tokensOut += out.tokensOut;
        if (piece.isNotEmpty) {
          final double sample = elapsed / piece.length;
          _msPerChar = _msPerChar <= 0 ? sample : (_msPerChar * 0.7) + (sample * 0.3);
        }
        return out;
      } catch (e) {
        final bool fatal = e is TrError && e.fatal;
        final String message = e is TrError ? e.message : e.toString();

        if (fatal || attempt >= _maxAttempts) {
          state.status = TrStatus.error;
          state.lastError = message;
          currentInfo = '';
          return null;
        }

        final int waitSeconds = _backoffSeconds[
            attempt - 1 < _backoffSeconds.length ? attempt - 1 : _backoffSeconds.length - 1];
        currentInfo = 'Retrying in ${waitSeconds}s (attempt $attempt) · $message';
        notifyListeners();

        int waited = 0;
        while (waited < waitSeconds * 1000) {
          if (_shouldStop()) {
            state.status = _stopRequested ? TrStatus.idle : TrStatus.paused;
            currentInfo = 'Stopped. Progress is saved.';
            return null;
          }
          await Future<void>.delayed(const Duration(milliseconds: 400));
          waited += 400;
        }
      }
    }
  }

  int _splitPoint(String piece) {
    final int mid = piece.length ~/ 2;
    int best = -1;
    int bestDistance = piece.length;

    void consider(int at) {
      if (at <= 0 || at >= piece.length) return;
      final int d = (at - mid).abs();
      if (d < bestDistance) {
        best = at;
        bestDistance = d;
      }
    }

    final int after = piece.indexOf('\n', mid);
    if (after >= 0) consider(after + 1);
    final int before = piece.lastIndexOf('\n', mid);
    if (before >= 0) consider(before + 1);

    if (best < 0 || bestDistance > piece.length ~/ 4) {
      for (final Match m in RegExp(r'[。！？”…]').allMatches(piece)) {
        consider(m.end);
      }
    }
    if (best < 0) best = safeCut(piece, mid);
    return best;
  }

  Future<void> redoFlagged() async {
    if (_loopActive || state.suspect.isEmpty) return;

    final Set<int> touched = <int>{};
    for (final String key in state.suspect) {
      final List<String> parts = key.split(':');
      if (parts.length != 2) continue;
      final int? c = int.tryParse(parts[0]);
      final int? k = int.tryParse(parts[1]);
      if (c == null || k == null) continue;
      final ChapterPlan? plan = state.chapters[c];
      if (plan == null || k < 0 || k >= plan.done.length) continue;
      plan.done[k] = false;
      plan.invalidate();
      touched.add(c);
    }
    state.suspect.clear();

    if (state.selection.isNotEmpty) {
      state.selection.addAll(touched);
      _invalidateScope();
    }
    state.invalidateProgress();
    state.charsDone = state.doneCharsAll;
    if (state.status == TrStatus.done) state.status = TrStatus.paused;
    await _saveState();
    notifyListeners();
  }

  Future<String> _previousTail(
    int chapter,
    int chunk,
    int contextChars,
    List<int> queue,
  ) async {
    if (contextChars <= 0) return '';
    int prevChapter = chapter;
    int prevChunk = chunk - 1;
    if (prevChunk < 0) {
      final int position = queue.indexOf(chapter);
      if (position <= 0) return '';
      prevChapter = queue[position - 1];
      final ChapterPlan? plan = state.chapters[prevChapter];
      if (plan == null || plan.chunkCount == 0) return '';
      prevChunk = plan.chunkCount - 1;
      if (!plan.done[prevChunk]) return '';
    } else {
      final ChapterPlan? plan = state.chapters[chapter];
      if (plan == null || prevChunk >= plan.done.length) return '';
      if (!plan.done[prevChunk]) return '';
    }
    final String text = await readTextFile(AppDirs.chunkFile(bookId, prevChapter, prevChunk));
    if (text.isEmpty) return '';
    if (text.length <= contextChars) return text;
    return text.substring(safeCut(text, text.length - contextChars));
  }

  Future<String> buildTranslation(BookMeta meta) async {
    final StringBuffer out = StringBuffer();
    for (int chapter = 0; chapter < meta.chapterCount; chapter++) {
      final ChapterPlan? plan = state.chapters[chapter];
      if (plan == null) continue;
      for (int chunk = 0; chunk < plan.chunkCount; chunk++) {
        if (!plan.done[chunk]) continue;
        final String text = await readTextFile(AppDirs.chunkFile(meta.id, chapter, chunk));
        if (text.trim().isEmpty) continue;
        out.write(text.trim());
        out.write('\n\n');
      }
    }
    return out.toString().trimRight();
  }

  int chapterDoneCount(int chapter) => state.chapters[chapter]?.doneCount ?? 0;

  int chapterChunkCount(int chapter) => state.chapters[chapter]?.chunkCount ?? 0;

  bool chapterComplete(int chapter) => state.chapters[chapter]?.complete ?? false;
}

class _Piece {
  _Piece(this.text, this.terms, this.flagged);

  final String text;
  final List<GlossaryTerm> terms;

  final bool flagged;
}
