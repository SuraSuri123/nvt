import 'dart:async';

import 'package:flutter/material.dart';

import '../core/native.dart';
import '../models.dart';
import '../services/library.dart';
import '../services/settings.dart';
import '../services/tr_manager.dart';
import 'bookmarks_screen.dart';
import 'common.dart';
import 'paginator.dart';
import 'reader_settings.dart';
import 'search_screen.dart';
import 'toc_screen.dart';
import 'translation_screen.dart';

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({super.key, required this.meta});

  final BookMeta meta;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late int _chapter;
  int _entryOffset = 0;
  bool _bars = false;

  int _page = 0;
  int _pages = 1;
  int _offset = 0;

  _ChapterHandle? _handle;
  Timer? _saveTimer;

  late bool _translated;
  int _textLength = 0;

  /// Where to land after a mode switch, as a fraction of the chapter.
  double _entryFraction = 0;

  @override
  void initState() {
    super.initState();
    _chapter = widget.meta.lastChapter.clamp(0, _maxChapter).toInt();
    _entryOffset = widget.meta.lastOffset;
    _offset = _entryOffset < 0 ? 0 : _entryOffset;
    _translated = SettingsService.i.s.reader.showTranslation;
    SettingsService.i.setLastBook(widget.meta.id);
    if (SettingsService.i.s.reader.keepAwake) {
      Native.keepScreenOn(true);
    }
  }

  int get _maxChapter =>
      widget.meta.chapterCount == 0 ? 0 : widget.meta.chapterCount - 1;

  @override
  void dispose() {
    _saveTimer?.cancel();
    _persist();
    Native.keepScreenOn(false);
    super.dispose();
  }

  void _persist() {
    widget.meta.lastChapter = _chapter;
    widget.meta.lastOffset = _offset;
    LibraryService.i.saveMeta(widget.meta);
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 900), _persist);
  }

  void _goChapter(int index, {int offset = 0}) {
    final int target = index.clamp(0, _maxChapter).toInt();
    setState(() {
      _chapter = target;
      _entryOffset = offset;
      _entryFraction = 0;
      _offset = offset < 0 ? 0 : offset;
      _page = 0;
      _pages = 1;
      _handle = null;
    });
    _persist();
  }

  void _onProgress(int offset, int page, int pages) {
    _offset = offset;
    if (_page != page || _pages != pages) {
      setState(() {
        _page = page;
        _pages = pages;
      });
    }
    _scheduleSave();
  }

  /// Switches between the source text and the translation, landing at roughly
  /// the same place in the chapter rather than back at the top.
  void _toggleTranslation() {
    final double fraction =
        _textLength > 0 ? (_offset / _textLength).clamp(0.0, 1.0).toDouble() : 0.0;
    setState(() {
      _translated = !_translated;
      _entryOffset = fraction <= 0 ? 0 : -2;
      _entryFraction = fraction;
      _page = 0;
      _pages = 1;
      _handle = null;
    });
    SettingsService.i.s.reader.showTranslation = _translated;
    SettingsService.i.save();
  }

  Future<void> _openToc() async {
    final int? target = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => TocScreen(meta: widget.meta, current: _chapter),
      ),
    );
    if (target != null && mounted) _goChapter(target);
  }

  Future<void> _openBookmarks() async {
    final Bookmark? target = await Navigator.of(context).push<Bookmark>(
      MaterialPageRoute<Bookmark>(
        builder: (_) => BookmarksScreen(meta: widget.meta),
      ),
    );
    if (target != null && mounted) {
      _goChapter(target.chapter, offset: target.offset);
    }
  }

  Future<void> _openSearch() async {
    final (int, int)? hit = await Navigator.of(context).push<(int, int)>(
      MaterialPageRoute<(int, int)>(
        builder: (_) => SearchScreen(meta: widget.meta),
      ),
    );
    if (hit != null && mounted) _goChapter(hit.$1, offset: hit.$2);
  }

  Future<void> _addBookmark() async {
    final String? note = await promptText(
      context,
      title: 'Add bookmark',
      label: 'Note (optional)',
      okLabel: 'Save',
    );
    if (note == null || !mounted) return;

    widget.meta.bookmarks.add(Bookmark(
      chapter: _chapter,
      offset: _offset,
      note: note,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    await LibraryService.i.saveMeta(widget.meta);
    if (mounted) snack(context, 'Bookmark added');
  }

  /// Queues just the chapter currently open, then shows the job screen.
  Future<void> _translateThisChapter() async {
    final TranslationManager m = TranslationManager.instance;
    if (m.busy && m.bookId != widget.meta.id) {
      snack(context, 'Another book is being translated right now.');
      return;
    }
    if (m.isRunning) {
      snack(context, 'Pause the running job before changing its scope.');
      return;
    }
    await m.load(widget.meta);
    await m.setSelection(<int>{_chapter});
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TranslationScreen(meta: widget.meta),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _goToPageDialog() async {
    final String? raw = await promptText(
      context,
      title: 'Go to page',
      label: 'Page 1 to $_pages in this chapter',
      okLabel: 'Go',
      digitsOnly: true,
    );
    if (raw == null || !mounted) return;
    final int? value = int.tryParse(raw);
    if (value == null) return;
    _handle?.jumpToPage((value - 1).clamp(0, _pages - 1).toInt());
  }

  @override
  Widget build(BuildContext context) {
    final ReaderSettings r = SettingsService.i.s.reader;
    final ThemeData theme = Theme.of(context);
    final (Color, Color) colors = readerColors(r, theme);
    final Color bg = colors.$1;
    final Color fg = colors.$2;

    final String chapterTitle = widget.meta.chapterCount == 0
        ? widget.meta.title
        : widget.meta.chapterTitles[_chapter.clamp(0, _maxChapter).toInt()];

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: LayoutBuilder(
                builder: (BuildContext ctx, BoxConstraints c) {
                  final String key =
                      '${widget.meta.id}|$_chapter|${c.maxWidth.round()}x${c.maxHeight.round()}'
                      '|${r.fontSize}|${r.lineHeight}|${r.marginH}|${r.marginV}'
                      '|${_translated ? 'en' : 'zh'}';
                  return _ChapterView(
                    key: ValueKey<String>(key),
                    bookId: widget.meta.id,
                    chapter: _chapter,
                    layoutKey: key,
                    translated: _translated,
                    initialOffset: _entryOffset,
                    entryFraction: _entryFraction,
                    onTextLength: (int n) => _textLength = n,
                    settings: r,
                    foreground: fg,
                    onReady: (_ChapterHandle h) => _handle = h,
                    onProgress: _onProgress,
                    onNextChapter: _chapter < _maxChapter
                        ? () => _goChapter(_chapter + 1)
                        : null,
                    onPrevChapter:
                        _chapter > 0 ? () => _goChapter(_chapter - 1, offset: -1) : null,
                    onToggleBars: () => setState(() => _bars = !_bars),
                  );
                },
              ),
            ),
            if (!_bars)
              Positioned(
                left: 0,
                right: 0,
                bottom: 4,
                child: IgnorePointer(
                  child: Center(
                    child: Text(
                      '${_chapter + 1}/${widget.meta.chapterCount} · ${_page + 1}/$_pages'
                      '${_translated ? ' · EN' : ''}',
                      style: TextStyle(fontSize: 11, color: fg.withOpacity(0.45)),
                    ),
                  ),
                ),
              ),
            if (_bars) ...<Widget>[
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Material(
                  color: theme.colorScheme.surface,
                  elevation: 2,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          IconButton(
                            icon: const Icon(Icons.arrow_back),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  widget.meta.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(
                                  chapterTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Icon(_translated ? Icons.translate : Icons.translate_outlined),
                            tooltip: _translated ? 'Show Chinese' : 'Show English',
                            color: _translated ? theme.colorScheme.primary : null,
                            onPressed: _toggleTranslation,
                          ),
                          IconButton(
                            icon: const Icon(Icons.search),
                            tooltip: 'Find in book',
                            onPressed: _openSearch,
                          ),
                          PopupMenuButton<String>(
                            onSelected: (String value) {
                              switch (value) {
                                case 'toc':
                                  _openToc();
                                  break;
                                case 'bookmarks':
                                  _openBookmarks();
                                  break;
                                case 'add':
                                  _addBookmark();
                                  break;
                                case 'page':
                                  _goToPageDialog();
                                  break;
                                case 'translate':
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => TranslationScreen(meta: widget.meta),
                                    ),
                                  );
                                  break;
                                case 'translate_this':
                                  _translateThisChapter();
                                  break;
                              }
                            },
                            itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
                              const PopupMenuItem<String>(
                                value: 'toc',
                                child: Text('Contents'),
                              ),
                              const PopupMenuItem<String>(
                                value: 'add',
                                child: Text('Add bookmark'),
                              ),
                              const PopupMenuItem<String>(
                                value: 'bookmarks',
                                child: Text('Bookmarks'),
                              ),
                              const PopupMenuItem<String>(
                                value: 'page',
                                child: Text('Go to page'),
                              ),
                              const PopupMenuItem<String>(
                                value: 'translate_this',
                                child: Text('Translate this chapter'),
                              ),
                              const PopupMenuItem<String>(
                                value: 'translate',
                                child: Text('Translate…'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Material(
                  color: theme.colorScheme.surface,
                  elevation: 2,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            IconButton(
                              icon: const Icon(Icons.chevron_left),
                              tooltip: 'Previous chapter',
                              onPressed:
                                  _chapter > 0 ? () => _goChapter(_chapter - 1) : null,
                            ),
                            Expanded(
                              child: Slider(
                                value: _page.toDouble().clamp(0, (_pages - 1).toDouble()).toDouble(),
                                min: 0,
                                max: (_pages - 1).toDouble() < 1 ? 1 : (_pages - 1).toDouble(),
                                onChanged: _pages > 1
                                    ? (double v) => _handle?.jumpToPage(v.round())
                                    : null,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.chevron_right),
                              tooltip: 'Next chapter',
                              onPressed: _chapter < _maxChapter
                                  ? () => _goChapter(_chapter + 1)
                                  : null,
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              'Chapter ${_chapter + 1} of ${widget.meta.chapterCount}'
                              '  ·  page ${_page + 1} of $_pages',
                              style: theme.textTheme.bodySmall,
                            ),
                            TextButton.icon(
                              icon: const Icon(Icons.text_fields, size: 18),
                              label: const Text('Display'),
                              onPressed: () async {
                                await showReaderSettings(context);
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// --------------------------------------------------------------- chapter view

class _ChapterHandle {
  _ChapterHandle(this.jumpToPage);

  final void Function(int) jumpToPage;
}

class _ChapterView extends StatefulWidget {
  const _ChapterView({
    super.key,
    required this.bookId,
    required this.chapter,
    required this.layoutKey,
    required this.translated,
    required this.initialOffset,
    required this.entryFraction,
    required this.onTextLength,
    required this.settings,
    required this.foreground,
    required this.onReady,
    required this.onProgress,
    required this.onNextChapter,
    required this.onPrevChapter,
    required this.onToggleBars,
  });

  final String bookId;
  final int chapter;

  /// Identifies the geometry and text settings this layout was measured for.
  final String layoutKey;

  /// Show the English translation rather than the source text.
  final bool translated;

  /// Where to open the chapter: a character offset, -1 for the last page, or
  /// -2 to use [entryFraction] instead.
  final int initialOffset;

  /// Position within the chapter, 0 to 1, used when initialOffset is -2.
  final double entryFraction;
  final ReaderSettings settings;
  final Color foreground;
  final void Function(_ChapterHandle) onReady;
  final void Function(int offset, int page, int pages) onProgress;

  /// Reports the length of the text actually shown, so the reader can map the
  /// position onto the other language when the mode is switched.
  final void Function(int length) onTextLength;
  final VoidCallback? onNextChapter;
  final VoidCallback? onPrevChapter;
  final VoidCallback onToggleBars;

  @override
  State<_ChapterView> createState() => _ChapterViewState();
}

class _ChapterViewState extends State<_ChapterView> {
  Paginator? _paginator;
  PageController? _controller;
  bool _loading = true;
  String _error = '';
  int _page = 0;
  int _lastFlip = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    try {
      final String text = widget.translated
          ? await LibraryService.i.readTranslatedChapter(widget.bookId, widget.chapter)
          : await LibraryService.i.readChapter(widget.bookId, widget.chapter);
      if (!mounted) return;
      if (widget.translated && text.trim().isEmpty) {
        setState(() {
          _loading = false;
          _error = 'This chapter has not been translated yet.';
        });
        return;
      }
      widget.onTextLength(text.length);
      final RenderObject? object = context.findRenderObject();
      final Size size = object is RenderBox && object.hasSize
          ? object.size
          : MediaQuery.of(context).size;

      final double width = size.width - widget.settings.marginH * 2;
      final double height = size.height - widget.settings.marginV * 2;

      final TextStyle style = TextStyle(
        fontSize: widget.settings.fontSize,
        height: widget.settings.lineHeight,
        color: widget.foreground,
      );
      final StrutStyle strut = StrutStyle(
        fontSize: widget.settings.fontSize,
        height: widget.settings.lineHeight,
        forceStrutHeight: true,
      );

      final Paginator paginator = Paginator(
        text: text,
        style: style,
        strut: strut,
        width: width > 40 ? width : 40,
        height: height > 40 ? height : 40,
      );

      // Measuring is the expensive part, so reuse it whenever the chapter and
      // the layout are unchanged.
      final PageLayout? cached = PaginationCache.get(widget.layoutKey);
      if (cached != null) {
        paginator.adopt(cached);
      } else {
        paginator.run();
        PaginationCache.put(widget.layoutKey, paginator.layout);
      }

      int page = 0;
      if (widget.initialOffset == -2) {
        page = paginator.pageForOffset((text.length * widget.entryFraction).round());
      } else if (widget.initialOffset < 0) {
        page = paginator.pageCount - 1;
      } else if (widget.initialOffset > 0) {
        page = paginator.pageForOffset(widget.initialOffset);
      }
      if (page < 0) page = 0;
      if (page >= paginator.pageCount) page = paginator.pageCount - 1;

      final PageController controller = PageController(initialPage: page);
      if (!mounted) return;
      setState(() {
        _paginator = paginator;
        _controller = controller;
        _page = page;
        _loading = false;
      });
      widget.onReady(_ChapterHandle(_jumpToPage));
      widget.onProgress(paginator.starts[page], page, paginator.pageCount);
      _warmNeighbours();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'This chapter could not be opened.';
      });
    }
  }

  /// Pulls the next and previous chapter into the text cache so a chapter
  /// turn does not have to hit storage.
  void _warmNeighbours() {
    final LibraryService lib = LibraryService.i;
    Future<String> read(int c) => widget.translated
        ? lib.readTranslatedChapter(widget.bookId, c)
        : lib.readChapter(widget.bookId, c);
    if (widget.onNextChapter != null) {
      unawaited(read(widget.chapter + 1));
    }
    if (widget.onPrevChapter != null && widget.chapter > 0) {
      unawaited(read(widget.chapter - 1));
    }
  }

  void _jumpToPage(int index) {
    final Paginator? paginator = _paginator;
    final PageController? controller = _controller;
    if (paginator == null || controller == null) return;
    final int target = index.clamp(0, paginator.pageCount - 1).toInt();
    if (!controller.hasClients) return;
    controller.jumpToPage(target);
  }

  void _onPageChanged(int index) {
    final Paginator? paginator = _paginator;
    if (paginator == null) return;
    setState(() => _page = index);
    widget.onProgress(paginator.starts[index], index, paginator.pageCount);
  }

  bool _flipAllowed() {
    final int now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastFlip < 650) return false;
    _lastFlip = now;
    return true;
  }

  void _tapAt(Offset position, Size size) {
    final double x = position.dx;
    if (x < size.width * 0.32) {
      _previousPage();
    } else if (x > size.width * 0.68) {
      _nextPage();
    } else {
      widget.onToggleBars();
    }
  }

  void _nextPage() {
    final Paginator? paginator = _paginator;
    final PageController? controller = _controller;
    if (paginator == null || controller == null || !controller.hasClients) return;
    if (_page + 1 < paginator.pageCount) {
      controller.jumpToPage(_page + 1);
    } else if (widget.onNextChapter != null && _flipAllowed()) {
      widget.onNextChapter!();
    }
  }

  void _previousPage() {
    final PageController? controller = _controller;
    if (controller == null || !controller.hasClients) return;
    if (_page > 0) {
      controller.jumpToPage(_page - 1);
    } else if (widget.onPrevChapter != null && _flipAllowed()) {
      widget.onPrevChapter!();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty) {
      return Center(
        child: Text(_error, style: TextStyle(color: widget.foreground)),
      );
    }
    final Paginator paginator = _paginator!;
    final ReaderSettings r = widget.settings;

    final TextStyle style = TextStyle(
      fontSize: r.fontSize,
      height: r.lineHeight,
      color: widget.foreground,
    );
    final StrutStyle strut = StrutStyle(
      fontSize: r.fontSize,
      height: r.lineHeight,
      forceStrutHeight: true,
    );

    return LayoutBuilder(
      builder: (BuildContext ctx, BoxConstraints c) {
        final Size size = Size(c.maxWidth, c.maxHeight);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (TapUpDetails d) => _tapAt(d.localPosition, size),
          child: NotificationListener<OverscrollNotification>(
            onNotification: (OverscrollNotification n) {
              if (n.overscroll > 8 && widget.onNextChapter != null && _flipAllowed()) {
                widget.onNextChapter!();
              } else if (n.overscroll < -8 &&
                  widget.onPrevChapter != null &&
                  _flipAllowed()) {
                widget.onPrevChapter!();
              }
              return false;
            },
            child: PageView.builder(
              controller: _controller,
              physics: const ClampingScrollPhysics(),
              itemCount: paginator.pageCount,
              onPageChanged: _onPageChanged,
              itemBuilder: (BuildContext ctx, int index) {
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: r.marginH,
                    vertical: r.marginV,
                  ),
                  child: Text(
                    paginator.pageText(index),
                    style: style,
                    strutStyle: strut,
                    maxLines: paginator.linesPerPage,
                    overflow: TextOverflow.clip,
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
