import 'package:flutter/material.dart';

import '../core/native.dart';
import '../core/util.dart';
import '../models.dart';
import '../services/export.dart';
import '../services/library.dart';
import '../services/settings.dart';
import 'common.dart';
import 'paginator.dart';
import 'pdf_screen.dart';
import 'reader_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'translation_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final LibraryService _lib = LibraryService.i;
  bool _importing = false;
  final ValueNotifier<String> _importStatus = ValueNotifier<String>('');
  bool _autoOpened = false;

  @override
  void initState() {
    super.initState();
    _lib.addListener(_onChange);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoReopen());
  }

  @override
  void dispose() {
    _lib.removeListener(_onChange);
    // The import dialog listens to this notifier. It is always popped before
    // this screen goes away, but guard anyway so a live listener can never
    // outlive the notifier it depends on.
    if (!_importing) _importStatus.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _maybeAutoReopen() async {
    if (_autoOpened) return;
    _autoOpened = true;
    if (!SettingsService.i.s.reader.autoReopen) return;
    final String id = SettingsService.i.s.lastBookId;
    if (id.isEmpty) return;
    final BookMeta? meta = _lib.byId(id);
    if (meta == null || !mounted) return;
    _open(meta);
  }

  Future<void> _import() async {
    if (_importing) return;
    PickedFile? picked;
    try {
      picked = await Native.pickFile();
    } catch (e) {
      if (mounted) snack(context, 'Could not open the file picker.');
      return;
    }
    if (picked == null) return;

    setState(() => _importing = true);
    _importStatus.value = 'Reading file…';

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('Importing'),
        content: Row(
          children: <Widget>[
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: _importStatus,
                builder: (BuildContext ctx, String value, Widget? _) => Text(value),
              ),
            ),
          ],
        ),
      ),
    );

    BookMeta? meta;
    String? error;
    try {
      meta = await _lib.importFile(picked, (String status) => _importStatus.value = status);
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }

    if (!mounted) return;
    Navigator.of(context).pop();
    setState(() => _importing = false);

    if (error != null) {
      snack(context, error);
      return;
    }
    if (meta != null) _open(meta);
  }

  Future<void> _open(BookMeta meta) async {
    await _lib.markOpened(meta);
    if (!mounted) return;
    if (meta.format == BookFormat.pdf) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => PdfScreen(meta: meta)),
      );
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ReaderScreen(meta: meta)),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _details(BookMeta meta) async {
    final double translated = await _lib.translatedFraction(meta);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(meta.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (meta.author.isNotEmpty) Text('Author: ${meta.author}'),
            Text('Format: ${formatLabel(meta.format)}'),
            if (meta.format == BookFormat.pdf)
              Text('Pages: ${meta.pdfPages}')
            else ...<Widget>[
              Text('Chapters: ${meta.chapterCount}'),
              Text('Characters: ${fmtInt(meta.totalChars)}'),
              Text('Translated: ${(translated * 100).round()}%'),
            ],
            Text('Added: ${relTime(meta.addedAt)}'),
            Text('Last opened: ${relTime(meta.lastOpenedAt)}'),
            Text('Bookmarks: ${meta.bookmarks.length}'),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _rename(BookMeta meta) async {
    final (String, String)? result = await promptTitleAuthor(
      context,
      title: meta.title,
      author: meta.author,
    );
    if (result == null || !mounted) return;
    meta.title = result.$1;
    meta.author = result.$2;
    await _lib.saveMeta(meta);
    if (mounted) setState(() {});
  }

  Future<void> _delete(BookMeta meta) async {
    final bool ok = await confirm(
      context,
      title: 'Delete book?',
      message: '"${meta.title}" and its translation will be removed from this device.',
      okLabel: 'Delete',
      destructive: true,
    );
    if (!ok) return;
    PaginationCache.clearBook(meta.id);
    await _lib.delete(meta);
    if (mounted) snack(context, 'Deleted');
  }

  Future<void> _export(BookMeta meta) async {
    try {
      final String path = await ExportService.exportTranslation(meta, partial: true);
      if (mounted) snack(context, 'Saved to $path');
    } catch (e) {
      if (mounted) snack(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<BookMeta> books = _lib.books;

    return Scaffold(
      appBar: AppBar(
        title: const Text('NVT'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Scan a folder for books',
            icon: const Icon(Icons.create_new_folder_outlined),
            onPressed: _importing
                ? null
                : () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const ScanScreen()),
                    );
                    if (mounted) setState(() {});
                  },
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              );
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _importing ? null : _import,
        icon: const Icon(Icons.add),
        label: const Text('Add book'),
      ),
      body: books.isEmpty
          ? const EmptyState(
              icon: Icons.library_books_outlined,
              title: 'Your library is empty',
              message: 'Add one file with the button below, or use the folder '
                  'icon above to scan a whole folder at once.',
            )
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 88),
              itemCount: books.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (BuildContext ctx, int index) {
                final BookMeta meta = books[index];
                final int readPercent = (meta.readFraction * 100).round();
                return ListTile(
                  onTap: () => _open(meta),
                  leading: Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      formatLabel(meta.format),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  title: Text(
                    meta.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    <String>[
                      if (meta.author.isNotEmpty) meta.author,
                      meta.format == BookFormat.pdf
                          ? '${meta.pdfPages} pages'
                          : '${meta.chapterCount} chapters',
                      '$readPercent% read',
                      relTime(meta.lastOpenedAt),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: PopupMenuButton<String>(
                    onSelected: (String value) {
                      switch (value) {
                        case 'translate':
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => TranslationScreen(meta: meta),
                            ),
                          );
                          break;
                        case 'export':
                          _export(meta);
                          break;
                        case 'rename':
                          _rename(meta);
                          break;
                        case 'details':
                          _details(meta);
                          break;
                        case 'delete':
                          _delete(meta);
                          break;
                      }
                    },
                    itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
                      if (meta.format != BookFormat.pdf)
                        const PopupMenuItem<String>(
                          value: 'translate',
                          child: Text('Translate'),
                        ),
                      if (meta.format != BookFormat.pdf)
                        const PopupMenuItem<String>(
                          value: 'export',
                          child: Text('Export translation'),
                        ),
                      const PopupMenuItem<String>(
                        value: 'rename',
                        child: Text('Rename'),
                      ),
                      const PopupMenuItem<String>(
                        value: 'details',
                        child: Text('Details'),
                      ),
                      const PopupMenuItem<String>(
                        value: 'delete',
                        child: Text('Delete'),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
