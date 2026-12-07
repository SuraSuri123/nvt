import 'package:flutter/material.dart';

import '../core/native.dart';
import '../core/util.dart';
import '../models.dart';
import '../services/library.dart';
import 'common.dart';

/// Picks a folder, lists the books inside it, and imports the chosen ones.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final LibraryService _lib = LibraryService.i;

  List<ScannedFile> _found = <ScannedFile>[];
  final Set<String> _selected = <String>{};
  final Set<String> _already = <String>{};

  bool _scanning = false;
  bool _importing = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    // A name that is already in the library, so the same book is not imported
    // twice by accident.
    for (final BookMeta b in _lib.books) {
      _already.add(b.title.toLowerCase());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _pickAndScan());
  }

  bool _isKnown(ScannedFile f) {
    String base = f.name;
    final int dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    return _already.contains(base.replaceAll('_', ' ').trim().toLowerCase());
  }

  Future<void> _pickAndScan() async {
    String? tree;
    try {
      tree = await Native.pickFolder();
    } catch (_) {
      if (mounted) snack(context, 'Could not open the folder picker.');
      return;
    }
    if (tree == null || !mounted) {
      // Cancelled at the picker, so there is nothing to show here.
      if (mounted && _found.isEmpty) Navigator.of(context).pop();
      return;
    }

    setState(() {
      _scanning = true;
      _status = 'Looking through the folder…';
    });

    List<ScannedFile> files;
    try {
      files = await Native.scanFolder(tree);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _status = 'Could not read that folder.';
      });
      return;
    }
    if (!mounted) return;

    files.sort((ScannedFile a, ScannedFile b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    setState(() {
      _found = files;
      _scanning = false;
      _selected
        ..clear()
        // Pre-tick everything not already in the library.
        ..addAll(files.where((ScannedFile f) => !_isKnown(f)).map((ScannedFile f) => f.uri));
      _status = files.isEmpty
          ? 'No TXT, EPUB, Markdown or PDF files in that folder.'
          : '${files.length} found';
    });
  }

  Future<void> _import() async {
    final List<ScannedFile> picked =
        _found.where((ScannedFile f) => _selected.contains(f.uri)).toList();
    if (picked.isEmpty) return;

    setState(() {
      _importing = true;
      _status = '';
    });

    int done = 0;
    final List<String> failed = <String>[];

    for (int i = 0; i < picked.length; i++) {
      if (!mounted) return;
      final ScannedFile f = picked[i];
      setState(() => _status = 'Importing ${i + 1} of ${picked.length}: ${f.name}');
      try {
        final PickedFile? staged = await Native.copyUri(f.uri);
        if (staged == null) {
          failed.add(f.name);
          continue;
        }
        await _lib.importFile(staged, (String _) {});
        done++;
      } catch (_) {
        // One bad file should not stop the rest of the batch.
        failed.add(f.name);
      }
    }

    if (!mounted) return;
    setState(() {
      _importing = false;
      _status = '';
    });
    Navigator.of(context).pop();
    snack(
      context,
      failed.isEmpty
          ? 'Imported $done ${done == 1 ? 'book' : 'books'}'
          : 'Imported $done, ${failed.length} failed: ${failed.take(2).join(', ')}'
              '${failed.length > 2 ? '…' : ''}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool busy = _scanning || _importing;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan a folder'),
        actions: <Widget>[
          if (!busy && _found.isNotEmpty)
            TextButton(
              onPressed: () => setState(() {
                if (_selected.length == _found.length) {
                  _selected.clear();
                } else {
                  _selected
                    ..clear()
                    ..addAll(_found.map((ScannedFile f) => f.uri));
                }
              }),
              child: Text(_selected.length == _found.length ? 'None' : 'All'),
            ),
          if (!busy)
            IconButton(
              tooltip: 'Pick another folder',
              icon: const Icon(Icons.folder_open),
              onPressed: _pickAndScan,
            ),
        ],
      ),
      bottomNavigationBar: _found.isEmpty
          ? null
          : BottomAppBar(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        _importing ? _status : '${_selected.length} selected',
                        style: theme.textTheme.bodySmall,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    FilledButton(
                      onPressed: busy || _selected.isEmpty ? null : _import,
                      child: Text(_importing ? 'Importing…' : 'Import'),
                    ),
                  ],
                ),
              ),
            ),
      body: Column(
        children: <Widget>[
          if (busy) const LinearProgressIndicator(minHeight: 2),
          if (_status.isNotEmpty && !_importing)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_status, style: theme.textTheme.bodySmall),
              ),
            ),
          Expanded(
            child: _found.isEmpty
                ? EmptyState(
                    icon: Icons.folder_open,
                    title: _scanning ? 'Scanning…' : 'Nothing found yet',
                    message: _scanning
                        ? 'Reading the folder you picked.'
                        : 'Pick a folder and NVT will list every TXT, EPUB, '
                            'Markdown and PDF inside it, including subfolders.',
                  )
                : ListView.builder(
                    itemCount: _found.length,
                    itemBuilder: (BuildContext ctx, int index) {
                      final ScannedFile f = _found[index];
                      final bool known = _isKnown(f);
                      return CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _selected.contains(f.uri),
                        onChanged: busy
                            ? null
                            : (bool? v) => setState(() {
                                  if (v == true) {
                                    _selected.add(f.uri);
                                  } else {
                                    _selected.remove(f.uri);
                                  }
                                }),
                        title: Text(
                          f.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          known
                              ? '${_size(f.size)} · already in your library'
                              : _size(f.size),
                          style: known
                              ? theme.textTheme.bodySmall
                                  ?.copyWith(color: theme.colorScheme.primary)
                              : theme.textTheme.bodySmall,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  String _size(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
    return '${fmtInt(bytes)} B';
  }
}
