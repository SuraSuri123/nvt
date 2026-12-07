enum BookFormat { txt, epub, md, pdf }

BookFormat formatFromName(String name) {
  final String lower = name.toLowerCase();
  if (lower.endsWith('.epub')) return BookFormat.epub;
  if (lower.endsWith('.pdf')) return BookFormat.pdf;
  if (lower.endsWith('.md') || lower.endsWith('.markdown')) return BookFormat.md;
  return BookFormat.txt;
}

String formatLabel(BookFormat f) {
  switch (f) {
    case BookFormat.txt:
      return 'TXT';
    case BookFormat.epub:
      return 'EPUB';
    case BookFormat.md:
      return 'MD';
    case BookFormat.pdf:
      return 'PDF';
  }
}

class Bookmark {
  Bookmark({
    required this.chapter,
    required this.offset,
    required this.note,
    required this.createdAt,
  });

  final int chapter;
  final int offset;
  final String note;
  final int createdAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'c': chapter,
        'o': offset,
        'n': note,
        't': createdAt,
      };

  static Bookmark fromJson(Map<String, dynamic> j) => Bookmark(
        chapter: (j['c'] as num?)?.toInt() ?? 0,
        offset: (j['o'] as num?)?.toInt() ?? 0,
        note: (j['n'] as String?) ?? '',
        createdAt: (j['t'] as num?)?.toInt() ?? 0,
      );
}

class BookMeta {
  BookMeta({
    required this.id,
    required this.title,
    required this.author,
    required this.format,
    required this.addedAt,
    required this.lastOpenedAt,
    required this.chapterTitles,
    required this.chapterLens,
    required this.pdfPages,
    required this.lastChapter,
    required this.lastOffset,
    required this.lastPdfPage,
    required this.bookmarks,
  });

  final String id;
  String title;
  String author;
  final BookFormat format;
  final int addedAt;
  int lastOpenedAt;
  List<String> chapterTitles;
  List<int> chapterLens;
  int pdfPages;
  int lastChapter;
  int lastOffset;
  int lastPdfPage;
  List<Bookmark> bookmarks;

  int get chapterCount => chapterTitles.length;

  int _totalCharsCache = -1;

  int get totalChars {
    if (_totalCharsCache >= 0) return _totalCharsCache;
    int sum = 0;
    for (final int v in chapterLens) {
      sum += v;
    }
    return _totalCharsCache = sum;
  }

  /// Call after replacing [chapterLens].
  void invalidateTotals() => _totalCharsCache = -1;

  /// Rough reading progress as a fraction between 0 and 1.
  double get readFraction {
    if (format == BookFormat.pdf) {
      if (pdfPages <= 1) return 0;
      return (lastPdfPage / (pdfPages - 1)).clamp(0.0, 1.0).toDouble();
    }
    final int total = totalChars;
    if (total <= 0) return 0;
    int before = 0;
    for (int i = 0; i < lastChapter && i < chapterLens.length; i++) {
      before += chapterLens[i];
    }
    final int done = before + lastOffset;
    return (done / total).clamp(0.0, 1.0).toDouble();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'author': author,
        'format': format.name,
        'addedAt': addedAt,
        'lastOpenedAt': lastOpenedAt,
        'chapterTitles': chapterTitles,
        'chapterLens': chapterLens,
        'pdfPages': pdfPages,
        'lastChapter': lastChapter,
        'lastOffset': lastOffset,
        'lastPdfPage': lastPdfPage,
        'bookmarks': bookmarks.map((Bookmark b) => b.toJson()).toList(),
      };

  static BookMeta fromJson(Map<String, dynamic> j) {
    BookFormat fmt = BookFormat.txt;
    final String raw = (j['format'] as String?) ?? 'txt';
    for (final BookFormat f in BookFormat.values) {
      if (f.name == raw) fmt = f;
    }
    return BookMeta(
      id: (j['id'] as String?) ?? '',
      title: (j['title'] as String?) ?? 'Untitled',
      author: (j['author'] as String?) ?? '',
      format: fmt,
      addedAt: (j['addedAt'] as num?)?.toInt() ?? 0,
      lastOpenedAt: (j['lastOpenedAt'] as num?)?.toInt() ?? 0,
      chapterTitles:
          ((j['chapterTitles'] as List<dynamic>?) ?? <dynamic>[]).map((dynamic e) => e.toString()).toList(),
      chapterLens: ((j['chapterLens'] as List<dynamic>?) ?? <dynamic>[])
          .map((dynamic e) => (e as num).toInt())
          .toList(),
      pdfPages: (j['pdfPages'] as num?)?.toInt() ?? 0,
      lastChapter: (j['lastChapter'] as num?)?.toInt() ?? 0,
      lastOffset: (j['lastOffset'] as num?)?.toInt() ?? 0,
      lastPdfPage: (j['lastPdfPage'] as num?)?.toInt() ?? 0,
      bookmarks: ((j['bookmarks'] as List<dynamic>?) ?? <dynamic>[])
          .map((dynamic e) => Bookmark.fromJson((e as Map).cast<String, dynamic>()))
          .toList(),
    );
  }
}

// ------------------------------------------------------------------ settings

enum ReaderTheme { light, dark, sepia, custom }

class ReaderSettings {
  ReaderSettings({
    this.fontSize = 19,
    this.lineHeight = 1.6,
    this.marginH = 18,
    this.marginV = 16,
    this.theme = ReaderTheme.light,
    this.customBg = 0xFF101418,
    this.customFg = 0xFFE6E6E6,
    this.keepAwake = false,
    this.autoReopen = true,
    this.showTranslation = false,
  });

  double fontSize;
  double lineHeight;
  double marginH;
  double marginV;
  ReaderTheme theme;
  int customBg;
  int customFg;
  bool keepAwake;
  bool autoReopen;

  /// Show the English translation in the reader instead of the source.
  bool showTranslation;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'marginH': marginH,
        'marginV': marginV,
        'theme': theme.name,
        'customBg': customBg,
        'customFg': customFg,
        'keepAwake': keepAwake,
        'autoReopen': autoReopen,
        'showTranslation': showTranslation,
      };

  static ReaderSettings fromJson(Map<String, dynamic> j) {
    ReaderTheme theme = ReaderTheme.light;
    final String raw = (j['theme'] as String?) ?? 'light';
    for (final ReaderTheme t in ReaderTheme.values) {
      if (t.name == raw) theme = t;
    }
    return ReaderSettings(
      fontSize: (j['fontSize'] as num?)?.toDouble() ?? 19,
      lineHeight: (j['lineHeight'] as num?)?.toDouble() ?? 1.6,
      marginH: (j['marginH'] as num?)?.toDouble() ?? 18,
      marginV: (j['marginV'] as num?)?.toDouble() ?? 16,
      theme: theme,
      customBg: (j['customBg'] as num?)?.toInt() ?? 0xFF101418,
      customFg: (j['customFg'] as num?)?.toInt() ?? 0xFFE6E6E6,
      keepAwake: (j['keepAwake'] as bool?) ?? false,
      autoReopen: (j['autoReopen'] as bool?) ?? true,
      showTranslation: (j['showTranslation'] as bool?) ?? false,
    );
  }
}

enum TrProviderKind { openai, anthropic, google }

String providerLabel(TrProviderKind kind) {
  switch (kind) {
    case TrProviderKind.openai:
      return 'OpenAI compatible';
    case TrProviderKind.anthropic:
      return 'Anthropic compatible';
    case TrProviderKind.google:
      return 'Google Translate API';
  }
}

class ProviderSettings {
  ProviderSettings({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    required this.timeoutSeconds,
    required this.temperature,
    required this.maxTokens,
    this.promptMode = 'auto',
    this.thinking = 'auto',
  });

  String baseUrl;
  String apiKey;
  String model;
  int timeoutSeconds;
  double temperature;
  int maxTokens;

  /// 'auto' picks the plain prompt for small translation-only models,
  /// 'full' always sends glossary and context, 'plain' always sends the bare
  /// instruction those models were trained on.
  String promptMode;

  /// Thinking for models that reason before answering: 'auto' turns it off
  /// for DeepSeek and leaves other models alone, 'off', 'low', or 'default'
  /// to send nothing and let the model decide.
  String thinking;

  static ProviderSettings defaults(TrProviderKind kind) {
    switch (kind) {
      case TrProviderKind.openai:
        return ProviderSettings(
          baseUrl: 'https://api.openai.com/v1',
          apiKey: '',
          model: 'gpt-4o-mini',
          timeoutSeconds: 120,
          temperature: 0.3,
          maxTokens: 4096,
        );
      case TrProviderKind.anthropic:
        return ProviderSettings(
          baseUrl: 'https://api.anthropic.com',
          apiKey: '',
          model: 'claude-sonnet-4-5',
          timeoutSeconds: 120,
          temperature: 0.3,
          maxTokens: 4096,
        );
      case TrProviderKind.google:
        return ProviderSettings(
          baseUrl: 'https://translation.googleapis.com',
          apiKey: '',
          model: '',
          timeoutSeconds: 60,
          temperature: 0,
          maxTokens: 0,
        );
    }
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        'timeoutSeconds': timeoutSeconds,
        'temperature': temperature,
        'maxTokens': maxTokens,
        'promptMode': promptMode,
        'thinking': thinking,
      };

  static ProviderSettings fromJson(Map<String, dynamic> j, TrProviderKind kind) {
    final ProviderSettings d = defaults(kind);
    return ProviderSettings(
      baseUrl: (j['baseUrl'] as String?) ?? d.baseUrl,
      apiKey: (j['apiKey'] as String?) ?? '',
      model: (j['model'] as String?) ?? d.model,
      timeoutSeconds: (j['timeoutSeconds'] as num?)?.toInt() ?? d.timeoutSeconds,
      temperature: (j['temperature'] as num?)?.toDouble() ?? d.temperature,
      maxTokens: (j['maxTokens'] as num?)?.toInt() ?? d.maxTokens,
      promptMode: (j['promptMode'] as String?) ?? 'auto',
      thinking: (j['thinking'] as String?) ?? 'auto',
    );
  }
}

class AppSettings {
  AppSettings({
    required this.reader,
    required this.provider,
    required this.providers,
    required this.chunkChars,
    required this.contextChars,
    required this.lastBookId,
    this.concurrency = 3,
  });

  ReaderSettings reader;
  TrProviderKind provider;
  Map<TrProviderKind, ProviderSettings> providers;
  int chunkChars;
  int contextChars;
  String lastBookId;

  /// How many chapters translate at once. Chunks inside a chapter stay in
  /// order, so the running context is never broken by this.
  int concurrency;

  ProviderSettings get active => providers[provider]!;

  static AppSettings initial() => AppSettings(
        reader: ReaderSettings(),
        provider: TrProviderKind.openai,
        providers: <TrProviderKind, ProviderSettings>{
          for (final TrProviderKind k in TrProviderKind.values)
            k: ProviderSettings.defaults(k),
        },
        chunkChars: 2000,
        contextChars: 500,
        lastBookId: '',
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'reader': reader.toJson(),
        'provider': provider.name,
        'providers': <String, dynamic>{
          for (final MapEntry<TrProviderKind, ProviderSettings> e in providers.entries)
            e.key.name: e.value.toJson(),
        },
        'chunkChars': chunkChars,
        'contextChars': contextChars,
        'lastBookId': lastBookId,
        'concurrency': concurrency,
      };

  static AppSettings fromJson(Map<String, dynamic> j) {
    final AppSettings out = AppSettings.initial();
    final Object? reader = j['reader'];
    if (reader is Map) {
      out.reader = ReaderSettings.fromJson(reader.cast<String, dynamic>());
    }
    final String kind = (j['provider'] as String?) ?? 'openai';
    for (final TrProviderKind k in TrProviderKind.values) {
      if (k.name == kind) out.provider = k;
    }
    final Object? providers = j['providers'];
    if (providers is Map) {
      for (final TrProviderKind k in TrProviderKind.values) {
        final Object? entry = providers[k.name];
        if (entry is Map) {
          out.providers[k] = ProviderSettings.fromJson(entry.cast<String, dynamic>(), k);
        }
      }
    }
    out.chunkChars = (j['chunkChars'] as num?)?.toInt() ?? 2000;
    out.contextChars = (j['contextChars'] as num?)?.toInt() ?? 500;
    out.lastBookId = (j['lastBookId'] as String?) ?? '';
    final int lanes = (j['concurrency'] as num?)?.toInt() ?? 3;
    out.concurrency = lanes < 1 ? 1 : (lanes > 8 ? 8 : lanes);
    return out;
  }
}

// ------------------------------------------------------------------ glossary

class GlossaryTerm {
  GlossaryTerm({
    required this.zh,
    required this.en,
    required this.category,
    List<String>? aliases,
    List<String>? badForms,
  })  : aliases = aliases ?? <String>[],
        badForms = badForms ?? <String>[];

  /// Primary Chinese form. Also the key this term is stored under.
  final String zh;
  String en;
  String category;

  /// Other Chinese forms that mean the same thing: titles, nicknames, short
  /// forms. They all translate to [en] so a character keeps one English name
  /// however the source refers to them.
  List<String> aliases;

  /// English spellings the model has used for this term by mistake. Recorded
  /// when a consistency fix is applied, then substituted out of every future
  /// chunk automatically so the same drift cannot come back.
  List<String> badForms;

  /// Every Chinese form this term covers.
  List<String> get forms => <String>[zh, ...aliases];

  bool appearsIn(String text) {
    if (text.contains(zh)) return true;
    for (final String a in aliases) {
      if (a.isNotEmpty && text.contains(a)) return true;
    }
    return false;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'zh': zh,
        'en': en,
        'c': category,
        if (aliases.isNotEmpty) 'a': aliases,
        if (badForms.isNotEmpty) 'b': badForms,
      };

  static GlossaryTerm fromJson(Map<String, dynamic> j) => GlossaryTerm(
        zh: (j['zh'] as String?) ?? '',
        en: (j['en'] as String?) ?? '',
        category: (j['c'] as String?) ?? 'other',
        aliases: <String>[
          for (final dynamic e in (j['a'] as List<dynamic>?) ?? <dynamic>[])
            if (e is String && e.trim().isNotEmpty) e.trim(),
        ],
        badForms: <String>[
          for (final dynamic e in (j['b'] as List<dynamic>?) ?? <dynamic>[])
            if (e is String && e.trim().isNotEmpty) e.trim(),
        ],
      );
}

class Glossary {
  Glossary(this.terms);

  final Map<String, GlossaryTerm> terms;

  static Glossary empty() => Glossary(<String, GlossaryTerm>{});

  /// True when this Chinese form is already covered, as a key or as an alias.
  bool knows(String zh) {
    if (zh.isEmpty) return false;
    if (terms.containsKey(zh)) return true;
    for (final GlossaryTerm t in terms.values) {
      if (t.aliases.contains(zh)) return true;
    }
    return false;
  }

  /// The first spelling wins so a name never changes mid book.
  bool addIfNew(GlossaryTerm term) {
    if (term.zh.isEmpty || term.en.isEmpty) return false;
    if (knows(term.zh)) return false;
    terms[term.zh] = term;
    return true;
  }

  List<GlossaryTerm> matching(String text) {
    final List<GlossaryTerm> out = <GlossaryTerm>[];
    for (final GlossaryTerm t in terms.values) {
      if (t.appearsIn(text)) out.add(t);
    }
    out.sort((GlossaryTerm a, GlossaryTerm b) => b.zh.length.compareTo(a.zh.length));
    if (out.length > 120) return out.sublist(0, 120);
    return out;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'terms': terms.values.map((GlossaryTerm t) => t.toJson()).toList(),
      };

  static Glossary fromJson(Map<String, dynamic> j) {
    final Map<String, GlossaryTerm> map = <String, GlossaryTerm>{};
    for (final dynamic e in (j['terms'] as List<dynamic>?) ?? <dynamic>[]) {
      final GlossaryTerm t = GlossaryTerm.fromJson((e as Map).cast<String, dynamic>());
      if (t.zh.isNotEmpty) map[t.zh] = t;
    }
    return Glossary(map);
  }
}

// ------------------------------------------------------------- job state

enum TrStatus { idle, running, paused, error, done }

class ChapterPlan {
  ChapterPlan({required this.cuts, required this.done});

  /// Chunk boundaries: chunk i spans cuts[i] .. cuts[i + 1].
  final List<int> cuts;
  final List<bool> done;

  int get chunkCount => done.length;

  int _doneCountCache = -1;

  int get doneCount {
    if (_doneCountCache >= 0) return _doneCountCache;
    int n = 0;
    for (final bool b in done) {
      if (b) n++;
    }
    return _doneCountCache = n;
  }

  bool get complete => doneCount == done.length && done.isNotEmpty;

  int _doneCharsCache = -1;

  /// Characters covered by the chunks that are already translated.
  int get doneChars {
    if (_doneCharsCache >= 0) return _doneCharsCache;
    int n = 0;
    for (int i = 0; i < done.length && i + 1 < cuts.length; i++) {
      if (done[i]) n += cuts[i + 1] - cuts[i];
    }
    return _doneCharsCache = n;
  }

  /// Call after flipping an entry in [done].
  void invalidate() {
    _doneCharsCache = -1;
    _doneCountCache = -1;
  }

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'cuts': cuts, 'done': done};

  static ChapterPlan fromJson(Map<String, dynamic> j) => ChapterPlan(
        cuts: ((j['cuts'] as List<dynamic>?) ?? <dynamic>[])
            .map((dynamic e) => (e as num).toInt())
            .toList(),
        done: ((j['done'] as List<dynamic>?) ?? <dynamic>[])
            .map((dynamic e) => e == true)
            .toList(),
      );
}

class JobState {
  JobState({
    required this.chunkChars,
    required this.chapters,
    required this.charsDone,
    required this.tokensIn,
    required this.tokensOut,
    required this.msSpent,
    required this.status,
    required this.lastError,
    required this.selection,
    Set<String>? suspect,
  }) : suspect = suspect ?? <String>{};

  int chunkChars;
  Map<int, ChapterPlan> chapters;
  int charsDone;
  int tokensIn;
  int tokensOut;
  int msSpent;
  TrStatus status;
  String lastError;

  /// Chapters the user picked. Empty means the whole book.
  Set<int> selection;

  /// Chunks whose reply still looked wrong after retrying, as "chapter:chunk".
  Set<String> suspect;

  static JobState empty(int chunkChars) => JobState(
        chunkChars: chunkChars,
        chapters: <int, ChapterPlan>{},
        charsDone: 0,
        tokensIn: 0,
        tokensOut: 0,
        msSpent: 0,
        status: TrStatus.idle,
        lastError: '',
        selection: <int>{},
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'chunkChars': chunkChars,
        // JSON object keys must be strings.
        'chapters': <String, dynamic>{
          for (final MapEntry<int, ChapterPlan> e in chapters.entries)
            e.key.toString(): e.value.toJson(),
        },
        'charsDone': charsDone,
        'tokensIn': tokensIn,
        'tokensOut': tokensOut,
        'msSpent': msSpent,
        'status': status == TrStatus.running ? TrStatus.paused.name : status.name,
        'lastError': lastError,
        'selection': selection.toList()..sort(),
        'suspect': suspect.toList()..sort(),
      };

  /// Chapters this job will actually work on, in order.
  List<int> targets(int chapterCount) {
    if (selection.isEmpty) {
      return List<int>.generate(chapterCount, (int i) => i);
    }
    final List<int> out =
        selection.where((int c) => c >= 0 && c < chapterCount).toList()..sort();
    if (out.isEmpty) return List<int>.generate(chapterCount, (int i) => i);
    return out;
  }

  /// Characters already translated across the given chapters.
  int doneCharsIn(Iterable<int> which) {
    int n = 0;
    for (final int c in which) {
      n += chapters[c]?.doneChars ?? 0;
    }
    return n;
  }

  int _doneAllCache = -1;

  /// Characters already translated anywhere in the book.
  int get doneCharsAll {
    if (_doneAllCache >= 0) return _doneAllCache;
    int n = 0;
    for (final ChapterPlan plan in chapters.values) {
      n += plan.doneChars;
    }
    return _doneAllCache = n;
  }

  /// Call whenever a chunk is marked done or a plan is replaced.
  void invalidateProgress() => _doneAllCache = -1;

  static JobState fromJson(Map<String, dynamic> j, int fallbackChunk) {
    TrStatus status = TrStatus.idle;
    final String raw = (j['status'] as String?) ?? 'idle';
    for (final TrStatus s in TrStatus.values) {
      if (s.name == raw) status = s;
    }
    if (status == TrStatus.running) status = TrStatus.paused;
    final Map<int, ChapterPlan> chapters = <int, ChapterPlan>{};
    final Object? raws = j['chapters'];
    if (raws is Map) {
      raws.forEach((Object? key, Object? value) {
        final int? index = int.tryParse(key.toString());
        if (index == null || value is! Map) return;
        chapters[index] = ChapterPlan.fromJson(value.cast<String, dynamic>());
      });
    }
    return JobState(
      chunkChars: (j['chunkChars'] as num?)?.toInt() ?? fallbackChunk,
      chapters: chapters,
      charsDone: (j['charsDone'] as num?)?.toInt() ?? 0,
      tokensIn: (j['tokensIn'] as num?)?.toInt() ?? 0,
      tokensOut: (j['tokensOut'] as num?)?.toInt() ?? 0,
      msSpent: (j['msSpent'] as num?)?.toInt() ?? 0,
      status: status,
      lastError: (j['lastError'] as String?) ?? '',
      selection: <int>{
        for (final dynamic e in (j['selection'] as List<dynamic>?) ?? <dynamic>[])
          if (e is num) e.toInt(),
      },
      suspect: <String>{
        for (final dynamic e in (j['suspect'] as List<dynamic>?) ?? <dynamic>[])
          if (e is String) e,
      },
    );
  }
}
