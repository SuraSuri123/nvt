import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/native.dart';
import '../core/util.dart';
import '../models.dart';
import '../services/glossary_tools.dart';
import '../services/library.dart';
import '../services/tr_manager.dart';
import 'common.dart';
import 'paginator.dart';

const List<String> _categories = <String>[
  'name',
  'place',
  'org',
  'realm',
  'skill',
  'item',
  'other',
];

class GlossaryScreen extends StatefulWidget {
  const GlossaryScreen({super.key, required this.meta});

  final BookMeta meta;

  @override
  State<GlossaryScreen> createState() => _GlossaryScreenState();
}

Future<int?> _applyChange({
  required BuildContext context,
  required BookMeta meta,
  required String label,
  required String progressTitle,
  required void Function(Glossary glossary) mutate,
  List<Rewrite> Function(Glossary glossary)? rewrites,
  required String Function(int changed) doneMessage,
  VoidCallback? onUndone,
}) async {
  final TranslationManager m = TranslationManager.instance;
  if (m.bookId != meta.id) {
    snack(context, 'Open this book in Translate first.');
    return null;
  }
  if (m.busy) {
    snack(context, 'Translation is busy. Pause it and try again.');
    return null;
  }
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);

  bool rolledBack = false;
  int? changed;
  try {
    changed = await runWithProgress<int?>(
      context,
      progressTitle,
      (void Function(String) report) => m.exclusive<int>(() async {
        try {
          await GlossaryTools.beginUndo(meta.id, label, m.glossary);
        } catch (_) {
          rolledBack = true;
          rethrow;
        }
        try {
          mutate(m.glossary);
          await m.saveGlossary();
          final List<Rewrite> edits =
              rewrites == null ? const <Rewrite>[] : rewrites(m.glossary);
          if (edits.isEmpty) return 0;
          final int n = await GlossaryTools.rewrite(
            meta: meta,
            state: m.state,
            edits: edits,
            readChapter: (int c) => LibraryService.i.readChapter(meta.id, c),
            glossary: m.glossary,
            progress: report,
          );
          if (n > 0) _forgetCachedText(meta.id);
          return n;
        } catch (_) {
          final Glossary? snapshot = await GlossaryTools.readUndoGlossary(meta.id);
          if (snapshot != null) {
            final int restored = await GlossaryTools.undo(meta.id);
            m.glossary = snapshot;
            if (restored > 0) _forgetCachedText(meta.id);
            rolledBack = true;
          }
          rethrow;
        }
      }),
    );
  } catch (e) {
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(
      content: Text(rolledBack
          ? 'Nothing was changed, but the earlier undo step is gone: $e'
          : 'Failed: $e. Check the glossary, or use Undo from the menu.'),
    ));
    return null;
  }

  if (changed == null) {
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      const SnackBar(content: Text('Translation is busy. Pause it and try again.')),
    );
    return null;
  }

  if (messenger != null) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(doneMessage(changed)),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => _undoLast(messenger, meta.id, onUndone),
        ),
      ),
    );
  }
  return changed;
}

void _forgetCachedText(String bookId) {
  LibraryService.i.invalidateTranslatedFraction(bookId);
  PaginationCache.clearBook(bookId);
}

bool _glossaryReady(BuildContext context, String bookId) {
  final TranslationManager m = TranslationManager.instance;
  if (m.bookId != bookId) {
    snack(context, 'Open this book in Translate first.');
    return false;
  }
  if (m.busy) {
    snack(context, 'Translation is busy. Pause it and try again.');
    return false;
  }
  return true;
}

bool _sameTerm(GlossaryTerm a, GlossaryTerm b) =>
    a.zh == b.zh &&
    a.en == b.en &&
    a.category == b.category &&
    listEquals(a.aliases, b.aliases) &&
    listEquals(a.badForms, b.badForms);

Future<void> _undoLast(
  ScaffoldMessengerState messenger,
  String bookId,
  VoidCallback? onUndone,
) async {
  void show(String text) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  if (TranslationManager.instance.bookId != bookId) {
    show('Open that book\'s glossary to undo this change.');
    return;
  }

  try {
    final int? restored = await TranslationManager.instance.undoLastRewrite();
    if (restored == null) {
      show('Translation is busy. Pause it and try again.');
      return;
    }
    if (restored < 0) {
      show('Nothing to undo. Starting a translation clears the undo step.');
      return;
    }
    if (restored > 0) PaginationCache.clearBook(bookId);
    onUndone?.call();
    show(restored == 0
        ? 'Undone.'
        : 'Undone. Restored $restored chunk${restored == 1 ? '' : 's'}.');
  } catch (e) {
    show('Undo failed: $e');
  }
}

String _chunks(int n) => '$n chunk${n == 1 ? '' : 's'}';

class _GlossaryScreenState extends State<GlossaryScreen> {
  final TranslationManager _m = TranslationManager.instance;
  final TextEditingController _filter = TextEditingController();
  String _query = '';
  bool _canUndo = false;
  String _undoLabel = '';
  bool _undoCheckQueued = false;

  @override
  void initState() {
    super.initState();
    _m.addListener(_onManager);
    _refreshUndo();
  }

  @override
  void dispose() {
    _m.removeListener(_onManager);
    _filter.dispose();
    super.dispose();
  }

  int _seenTerms = -1;
  bool _undoRecheck = false;

  void _onManager() {
    _chunkCountCache = -1;
    if (!mounted) return;
    final int terms = _m.glossary.terms.length;
    if (_m.isRunning && terms == _seenTerms) return;
    _seenTerms = terms;
    setState(() {});
    if (!_m.isRunning) _refreshUndo();
  }

  Future<void> _refreshUndo() async {
    if (_undoCheckQueued) {
      _undoRecheck = true;
      return;
    }
    _undoCheckQueued = true;
    try {
      do {
        _undoRecheck = false;
        final bool can = await GlossaryTools.hasUndo(widget.meta.id);
        final String label = can ? await GlossaryTools.undoLabel(widget.meta.id) : '';
        if (!mounted) return;
        if (can != _canUndo || label != _undoLabel) {
          setState(() {
            _canUndo = can;
            _undoLabel = label;
          });
        }
      } while (_undoRecheck);
    } finally {
      _undoCheckQueued = false;
    }
  }

  Glossary get _g => _m.glossary;

  int _chunkCountCache = -1;

  int get _translatedChunks {
    if (_chunkCountCache >= 0) return _chunkCountCache;
    int n = 0;
    for (final ChapterPlan plan in _m.state.chapters.values) {
      n += plan.doneCount;
    }
    return _chunkCountCache = n;
  }

  Future<void> _edit({GlossaryTerm? existing}) async {
    if (!_glossaryReady(context, widget.meta.id)) return;
    final GlossaryTerm? result = await showDialog<GlossaryTerm>(
      context: context,
      builder: (BuildContext ctx) => _TermDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    if (result.zh.isEmpty || result.en.isEmpty) return;
    if (existing != null && _sameTerm(existing, result)) return;
    if (existing == null && _g.knows(result.zh)) {
      snack(context, '${result.zh} is already in the glossary. Edit that entry instead.');
      return;
    }

    final String oldEn = existing?.en ?? '';
    bool rewrite = false;
    if (oldEn.isNotEmpty && oldEn != result.en && _translatedChunks > 0) {
      rewrite = await confirm(
        context,
        title: 'Update finished chapters too?',
        message: '"$oldEn" becomes "${result.en}" in finished chunks whose Chinese '
            'text contains ${result.zh} or its other forms. Cancel changes the '
            'glossary only, for chapters translated from now on. Either way you '
            'can undo it.',
        okLabel: 'Update chapters',
      );
      if (!mounted) return;
    }

    await _applyChange(
      context: context,
      meta: widget.meta,
      label: existing == null ? 'Add ${result.zh}' : 'Edit ${result.zh}',
      progressTitle: rewrite ? 'Updating translations' : 'Saving',
      mutate: (Glossary g) => g.terms[result.zh] = result,
      rewrites: rewrite
          ? (Glossary g) => <Rewrite>[
                Rewrite(from: oldEn, to: result.en, forms: result.forms),
              ]
          : null,
      doneMessage: (int n) => rewrite
          ? 'Saved. Updated ${_chunks(n)}.'
          : existing == null
              ? 'Added ${result.zh}.'
              : 'Saved.',
    );
    _refreshUndo();
  }

  Future<void> _merge(GlossaryTerm source) async {
    if (!_glossaryReady(context, widget.meta.id)) return;
    final GlossaryTerm? target = await Navigator.of(context).push<GlossaryTerm>(
      MaterialPageRoute<GlossaryTerm>(
        builder: (_) => _MergeTargetScreen(glossary: _g, source: source),
      ),
    );
    if (target == null || !mounted) return;
    if (target.zh == source.zh) return;

    final String sourceZh = source.zh;
    final String targetZh = target.zh;
    final String oldEn = source.en;
    final String newEn = target.en;
    final List<String> sourceForms = List<String>.of(source.forms);
    final List<String> sourceBad = List<String>.of(source.badForms);

    bool rewrite = false;
    if (oldEn != newEn && _translatedChunks > 0) {
      rewrite = await confirm(
        context,
        title: 'Update finished chapters too?',
        message: '$sourceZh becomes another form of $targetZh. "$oldEn" becomes '
            '"$newEn" in finished chunks whose Chinese text contains $sourceZh. '
            'Cancel merges the glossary only. Either way you can undo it.',
        okLabel: 'Update chapters',
      );
      if (!mounted) return;
    }

    await _applyChange(
      context: context,
      meta: widget.meta,
      label: 'Merge $sourceZh into $targetZh',
      progressTitle: rewrite ? 'Updating translations' : 'Saving',
      mutate: (Glossary g) {
        final GlossaryTerm? into = g.terms[targetZh];
        if (into == null) return;
        for (final String form in sourceForms) {
          if (form != into.zh && !into.aliases.contains(form)) into.aliases.add(form);
        }
        for (final String bad in <String>[...sourceBad, oldEn]) {
          if (bad.isNotEmpty && bad != into.en && !into.badForms.contains(bad)) {
            into.badForms.add(bad);
          }
        }
        g.terms.remove(sourceZh);
      },
      rewrites: rewrite
          ? (Glossary g) => <Rewrite>[Rewrite(from: oldEn, to: newEn, forms: sourceForms)]
          : null,
      doneMessage: (int n) => rewrite
          ? '$sourceZh merged into $newEn. Updated ${_chunks(n)}.'
          : '$sourceZh merged into $newEn.',
    );
    _refreshUndo();
  }

  Future<void> _delete(GlossaryTerm t) async {
    if (!_glossaryReady(context, widget.meta.id)) return;
    final String zh = t.zh;
    await _applyChange(
      context: context,
      meta: widget.meta,
      label: 'Delete $zh',
      progressTitle: 'Saving',
      mutate: (Glossary g) => g.terms.remove(zh),
      doneMessage: (int n) => 'Deleted $zh.',
    );
    _refreshUndo();
  }

  Future<void> _undo() async {
    final bool ok = await confirm(
      context,
      title: 'Undo last change?',
      message: _undoLabel.isEmpty
          ? 'The glossary and any chapters it rewrote go back to how they were.'
          : '"$_undoLabel" is reversed. The glossary and any chapters it '
              'rewrote go back to how they were.',
      okLabel: 'Undo',
    );
    if (!ok || !mounted) return;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    await _undoLast(messenger, widget.meta.id, null);
    _refreshUndo();
  }

  Future<void> _export() async {
    try {
      final String path = await GlossaryTools.export(widget.meta, _g);
      if (mounted) snack(context, 'Saved to $path');
    } catch (e) {
      if (mounted) snack(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _import() async {
    if (!_glossaryReady(context, widget.meta.id)) return;
    PickedFile? picked;
    try {
      picked = await Native.pickFile();
    } catch (_) {
      if (mounted) snack(context, 'Could not open the file picker.');
      return;
    }
    if (picked == null) return;
    if (!mounted) {
      await deleteFileIfExists(picked.path);
      return;
    }

    List<GlossaryTerm> incoming;
    try {
      incoming = await GlossaryTools.readFile(picked.path);
    } catch (e) {
      if (mounted) snack(context, e.toString().replaceFirst('Exception: ', ''));
      return;
    } finally {
      await deleteFileIfExists(picked.path);
    }
    if (!mounted) return;

    final String? mode = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Import ${incoming.length} terms'),
        content: const Text(
          'Keep mine wins on any conflict, which protects spellings already '
          'used in finished chapters. Overwrite replaces them with the '
          'imported spelling. Either way you can undo it.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('keep'),
            child: const Text('Keep mine'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('overwrite'),
            child: const Text('Overwrite'),
          ),
        ],
      ),
    );
    if (mode == null || !mounted) return;

    (int, int) counts = (0, 0);
    await _applyChange(
      context: context,
      meta: widget.meta,
      label: 'Import ${incoming.length} terms',
      progressTitle: 'Importing',
      mutate: (Glossary g) =>
          counts = GlossaryTools.merge(g, incoming, overwrite: mode == 'overwrite'),
      doneMessage: (int n) => '${counts.$1} added, ${counts.$2} updated.',
    );
    _refreshUndo();
  }

  Future<void> _check() async {
    final List<GlossaryIssue> quick = GlossaryTools.quickCheck(_g);

    if (_translatedChunks == 0) {
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _IssuesScreen(
            issues: quick,
            scanned: false,
            meta: widget.meta,
          ),
        ),
      );
      return;
    }

    List<GlossaryIssue> deep = <GlossaryIssue>[];
    try {
      deep = await runWithProgress<List<GlossaryIssue>>(
        context,
        'Checking translations',
        (void Function(String) report) => GlossaryTools.deepScan(
          meta: widget.meta,
          state: _m.state,
          glossary: _g,
          readChapter: (int c) => LibraryService.i.readChapter(widget.meta.id, c),
          progress: report,
        ),
      );
    } catch (e) {
      if (mounted) snack(context, 'Check failed: $e');
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _IssuesScreen(
          issues: <GlossaryIssue>[...quick, ...deep],
          scanned: true,
          meta: widget.meta,
        ),
      ),
    );
    if (mounted) setState(() {});
    _refreshUndo();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<GlossaryTerm> terms = _g.terms.values.where((GlossaryTerm t) {
      if (_query.isEmpty) return true;
      final String q = _query.toLowerCase();
      return t.zh.contains(_query) ||
          t.en.toLowerCase().contains(q) ||
          t.aliases.any((String a) => a.contains(_query));
    }).toList()
      ..sort((GlossaryTerm a, GlossaryTerm b) =>
          a.en.toLowerCase().compareTo(b.en.toLowerCase()));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Glossary'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Check consistency',
            icon: const Icon(Icons.rule),
            onPressed: _check,
          ),
          PopupMenuButton<String>(
            onSelected: (String value) {
              switch (value) {
                case 'undo':
                  _undo();
                  break;
                case 'import':
                  _import();
                  break;
                case 'export':
                  _export();
                  break;
              }
            },
            itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'undo',
                enabled: _canUndo && !_m.busy,
                child: Text(_undoLabel.isEmpty ? 'Undo last change' : 'Undo: $_undoLabel'),
              ),
              const PopupMenuItem<String>(
                value: 'import',
                child: Text('Import from file'),
              ),
              const PopupMenuItem<String>(
                value: 'export',
                child: Text('Export to Downloads'),
              ),
            ],
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TextField(
              controller: _filter,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search),
                hintText: 'Search terms',
                border: OutlineInputBorder(),
              ),
              onChanged: (String v) => setState(() => _query = v.trim()),
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _edit(),
        child: const Icon(Icons.add),
      ),
      body: terms.isEmpty
          ? const EmptyState(
              icon: Icons.menu_book_outlined,
              title: 'No terms yet',
              message: 'Names and places are collected automatically while '
                  'translating. You can also add them by hand, or import a list '
                  'you already have.',
            )
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 88),
              itemCount: terms.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (BuildContext ctx, int index) {
                final GlossaryTerm t = terms[index];
                final List<String> notes = <String>[
                  t.category,
                  if (t.aliases.isNotEmpty) 'also ${t.aliases.join(', ')}',
                  if (t.badForms.isNotEmpty) 'fixes ${t.badForms.join(', ')}',
                ];
                return ListTile(
                  dense: true,
                  title: Text('${t.zh}  →  ${t.en}'),
                  subtitle: Text(
                    notes.join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: notes.length == 1
                        ? null
                        : theme.textTheme.bodySmall
                            ?.copyWith(color: theme.colorScheme.primary),
                  ),
                  onTap: () => _edit(existing: t),
                  trailing: PopupMenuButton<String>(
                    onSelected: (String value) {
                      switch (value) {
                        case 'edit':
                          _edit(existing: t);
                          break;
                        case 'merge':
                          _merge(t);
                          break;
                        case 'delete':
                          _delete(t);
                          break;
                      }
                    },
                    itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
                      const PopupMenuItem<String>(value: 'edit', child: Text('Edit')),
                      const PopupMenuItem<String>(
                        value: 'merge',
                        child: Text('Merge into…'),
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

class _TermDialog extends StatefulWidget {
  const _TermDialog({required this.existing});

  final GlossaryTerm? existing;

  @override
  State<_TermDialog> createState() => _TermDialogState();
}

class _TermDialogState extends State<_TermDialog> {
  late final TextEditingController _zh;
  late final TextEditingController _en;
  late final TextEditingController _aliases;
  late final TextEditingController _bad;
  late String _category;

  @override
  void initState() {
    super.initState();
    _zh = TextEditingController(text: widget.existing?.zh ?? '');
    _en = TextEditingController(text: widget.existing?.en ?? '');
    _aliases = TextEditingController(
      text: (widget.existing?.aliases ?? <String>[]).join(', '),
    );
    _bad = TextEditingController(
      text: (widget.existing?.badForms ?? <String>[]).join(', '),
    );
    final String initial = widget.existing?.category ?? 'name';
    _category = _categories.contains(initial) ? initial : 'other';
  }

  @override
  void dispose() {
    _zh.dispose();
    _en.dispose();
    _aliases.dispose();
    _bad.dispose();
    super.dispose();
  }

  List<String> _split(String text) => text
      .split(RegExp(r'[,，\n]'))
      .map((String s) => s.trim())
      .where((String s) => s.isNotEmpty)
      .toList();

  void _submit() {
    final String zh = _zh.text.trim();
    final String en = _en.text.trim();
    final List<String> aliases = _split(_aliases.text).where((String s) => s != zh).toList();
    final List<String> badForms = _split(_bad.text).where((String s) => s != en).toList();
    Navigator.of(context).pop(
      GlossaryTerm(
        zh: zh,
        en: en,
        category: _category,
        aliases: aliases,
        badForms: badForms,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isNew = widget.existing == null;
    return AlertDialog(
      title: Text(isNew ? 'Add term' : 'Edit term'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _zh,
              enabled: isNew,
              autofocus: isNew,
              decoration: const InputDecoration(
                labelText: 'Chinese',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _en,
              autofocus: !isNew,
              decoration: const InputDecoration(
                labelText: 'English',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _aliases,
              decoration: const InputDecoration(
                labelText: 'Other Chinese forms',
                helperText: 'Titles, nicknames, short forms. Separate with commas.',
                helperMaxLines: 2,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _bad,
              decoration: const InputDecoration(
                labelText: 'Wrong English forms',
                helperText: 'Replaced with the English above in newly translated '
                    'chunks that contain this term. Delete one to stop that.',
                helperMaxLines: 3,
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _category,
              decoration: const InputDecoration(
                labelText: 'Category',
                border: OutlineInputBorder(),
              ),
              items: _categories
                  .map((String v) =>
                      DropdownMenuItem<String>(value: v, child: Text(v)))
                  .toList(),
              onChanged: (String? v) {
                if (v != null) setState(() => _category = v);
              },
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}

class _MergeTargetScreen extends StatefulWidget {
  const _MergeTargetScreen({required this.glossary, required this.source});

  final Glossary glossary;
  final GlossaryTerm source;

  @override
  State<_MergeTargetScreen> createState() => _MergeTargetScreenState();
}

class _MergeTargetScreenState extends State<_MergeTargetScreen> {
  final TextEditingController _filter = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<GlossaryTerm> options = widget.glossary.terms.values
        .where((GlossaryTerm t) => t.zh != widget.source.zh)
        .where((GlossaryTerm t) {
      if (_query.isEmpty) return true;
      return t.zh.contains(_query) ||
          t.en.toLowerCase().contains(_query.toLowerCase());
    }).toList()
      ..sort((GlossaryTerm a, GlossaryTerm b) =>
          a.en.toLowerCase().compareTo(b.en.toLowerCase()));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Merge into'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TextField(
              controller: _filter,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search),
                hintText: 'Search terms',
                border: OutlineInputBorder(),
              ),
              onChanged: (String v) => setState(() => _query = v.trim()),
            ),
          ),
        ),
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '${widget.source.zh} → ${widget.source.en} will be folded into the '
              'term you pick. Its Chinese forms become alternatives of that term.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: options.isEmpty
                ? const EmptyState(
                    icon: Icons.search_off,
                    title: 'Nothing to merge into',
                    message: 'Add or keep at least one other term first.',
                  )
                : ListView.separated(
                    itemCount: options.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (BuildContext ctx, int index) {
                      final GlossaryTerm t = options[index];
                      return ListTile(
                        dense: true,
                        title: Text('${t.zh}  →  ${t.en}'),
                        subtitle: Text(t.category),
                        onTap: () => Navigator.of(context).pop(t),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _IssuesScreen extends StatefulWidget {
  const _IssuesScreen({
    required this.issues,
    required this.scanned,
    required this.meta,
  });

  final List<GlossaryIssue> issues;
  final bool scanned;
  final BookMeta meta;

  @override
  State<_IssuesScreen> createState() => _IssuesScreenState();
}

class _IssuesScreenState extends State<_IssuesScreen> {
  final TranslationManager _m = TranslationManager.instance;

  final Set<String> _handled = <String>{};

  List<GlossaryIssue> get _fixable => widget.issues
      .where((GlossaryIssue i) =>
          i.kind == 'missing' &&
          !_handled.contains(i.zh) &&
          (i.best?.confident ?? false))
      .toList();

  IconData _icon(String kind) {
    switch (kind) {
      case 'missing':
        return Icons.report_gmailerrorred;
      case 'similar':
        return Icons.call_split;
      default:
        return Icons.merge;
    }
  }

  Future<void> _normalize(GlossaryIssue issue, String wrongForm) async {
    if (!_glossaryReady(context, widget.meta.id)) return;
    final GlossaryTerm? term = _m.glossary.terms[issue.zh];
    if (term == null) return;
    final String zh = issue.zh;
    final bool ok = await confirm(
      context,
      title: 'Replace "$wrongForm"?',
      message: 'In finished chunks whose Chinese text contains $zh and whose '
          'translation does not already use "${term.en}", "$wrongForm" becomes '
          '"${term.en}". Chapters translated later are corrected the same way. '
          'You can undo this.',
      okLabel: 'Replace',
    );
    if (!ok || !mounted) return;

    final int? changed = await _applyChange(
      context: context,
      meta: widget.meta,
      label: 'Replace $wrongForm',
      progressTitle: 'Replacing "$wrongForm"',
      mutate: (Glossary g) {
        final GlossaryTerm? t = g.terms[zh];
        if (t != null && !t.badForms.contains(wrongForm)) t.badForms.add(wrongForm);
      },
      rewrites: (Glossary g) {
        final GlossaryTerm? t = g.terms[zh];
        if (t == null) return const <Rewrite>[];
        return <Rewrite>[Rewrite(from: wrongForm, to: t.en, forms: t.forms, expect: t.en)];
      },
      doneMessage: (int n) => 'Replaced in ${_chunks(n)}.',
      onUndone: () => _unhandle(<String>[zh]),
    );
    if (changed == null || !mounted) return;
    setState(() => _handled.add(zh));
  }

  Future<void> _adopt(GlossaryIssue issue, String variant) async {
    if (!_glossaryReady(context, widget.meta.id)) return;
    final GlossaryTerm? term = _m.glossary.terms[issue.zh];
    if (term == null) return;
    final String zh = issue.zh;
    final String oldEn = term.en;
    final bool ok = await confirm(
      context,
      title: 'Use "$variant" instead?',
      message: '$zh becomes "$variant" in the glossary. "$oldEn" becomes '
          '"$variant" in finished chunks whose Chinese text contains $zh, and '
          '"$oldEn" is recorded as a wrong form. You can undo this.',
      okLabel: 'Use "$variant"',
    );
    if (!ok || !mounted) return;

    final int? changed = await _applyChange(
      context: context,
      meta: widget.meta,
      label: 'Use $variant for $zh',
      progressTitle: 'Switching to "$variant"',
      mutate: (Glossary g) {
        final GlossaryTerm? t = g.terms[zh];
        if (t == null) return;
        t.en = variant;
        t.badForms.remove(variant);
        if (!t.badForms.contains(oldEn)) t.badForms.add(oldEn);
      },
      rewrites: (Glossary g) {
        final GlossaryTerm? t = g.terms[zh];
        if (t == null) return const <Rewrite>[];
        return <Rewrite>[Rewrite(from: oldEn, to: variant, forms: t.forms)];
      },
      doneMessage: (int n) => '$zh is now "$variant". Updated ${_chunks(n)}.',
      onUndone: () => _unhandle(<String>[zh]),
    );
    if (changed == null || !mounted) return;
    setState(() => _handled.add(zh));
  }

  Future<void> _fixAll() async {
    if (!_glossaryReady(context, widget.meta.id)) return;
    final List<GlossaryIssue> batch = _fixable;
    if (batch.isEmpty) return;

    final bool ok = await confirm(
      context,
      title: 'Fix ${batch.length} terms?',
      message: 'For each term, the likely wrong spelling becomes the glossary '
          'spelling, only in finished chunks whose Chinese text contains that '
          'term and whose translation does not already use the right spelling. '
          'Whole words only. You can undo all of it in one step.',
      okLabel: 'Fix all',
    );
    if (!ok || !mounted) return;

    final List<(String, String)> pairs = <(String, String)>[
      for (final GlossaryIssue issue in batch)
        if (issue.best != null) (issue.zh, issue.best!.text),
    ];

    final int? changed = await _applyChange(
      context: context,
      meta: widget.meta,
      label: 'Fix ${pairs.length} terms',
      progressTitle: 'Fixing ${pairs.length} terms',
      mutate: (Glossary g) {
        for (final (String zh, String wrong) in pairs) {
          final GlossaryTerm? t = g.terms[zh];
          if (t != null && !t.badForms.contains(wrong)) t.badForms.add(wrong);
        }
      },
      rewrites: (Glossary g) => <Rewrite>[
        for (final (String zh, String wrong) in pairs)
          if (g.terms[zh] != null)
            Rewrite(
              from: wrong,
              to: g.terms[zh]!.en,
              forms: g.terms[zh]!.forms,
              expect: g.terms[zh]!.en,
            ),
      ],
      doneMessage: (int n) => 'Fixed ${pairs.length} terms across ${_chunks(n)}.',
      onUndone: () => _unhandle(<String>[for (final (String zh, String _) in pairs) zh]),
    );
    if (changed == null || !mounted) return;
    setState(() {
      for (final (String zh, String _) in pairs) {
        _handled.add(zh);
      }
    });
  }

  void _unhandle(List<String> keys) {
    if (!mounted) return;
    setState(() => _handled.removeAll(keys));
  }

  Future<void> _open(GlossaryIssue issue) async {
    if (issue.kind != 'missing') return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (BuildContext ctx) {
        final ThemeData theme = Theme.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(issue.title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                  issue.variants.isEmpty
                      ? 'Nothing stood out as a replacement. The passage may '
                          'refer to this indirectly, or the model dropped it. '
                          'Reading one of the chapters is the only way to tell.'
                      : 'Ranked by how exclusive each spelling is to the chunks '
                          'missing "${issue.en}".',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                for (final TermVariant v in issue.variants) ...<Widget>[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: theme.colorScheme.outlineVariant),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                v.text,
                                style: theme.textTheme.titleSmall,
                              ),
                            ),
                            if (v.confident)
                              Icon(Icons.verified,
                                  size: 16, color: theme.colorScheme.primary),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'in ${v.inMisses} of ${v.global} chunks that contain it '
                          '· ${(v.exclusivity * 100).round()}% exclusive',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: <Widget>[
                            FilledButton(
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                _normalize(issue, v.text);
                              },
                              child: Text('Replace with ${issue.en}'),
                            ),
                            OutlinedButton(
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                _adopt(issue, v.text);
                              },
                              child: const Text('Keep this instead'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                if (issue.chapter >= 0)
                  Text(
                    'First seen in chapter ${issue.chapter + 1}.',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final int confident = _fixable.length;

    return Scaffold(
      appBar: AppBar(title: const Text('Consistency')),
      floatingActionButton: confident == 0
          ? null
          : FloatingActionButton.extended(
              onPressed: _fixAll,
              icon: const Icon(Icons.auto_fix_high),
              label: Text('Fix $confident'),
            ),
      body: widget.issues.isEmpty
          ? EmptyState(
              icon: Icons.verified_outlined,
              title: 'Nothing looks wrong',
              message: widget.scanned
                  ? 'Every glossary term shows up where it should in the '
                      'chapters translated so far.'
                  : 'No conflicting spellings in the glossary. Translate some '
                      'chapters to also check the output.',
            )
          : ListView.separated(
              padding: const EdgeInsets.only(bottom: 88),
              itemCount: widget.issues.length + 1,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (BuildContext ctx, int index) {
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '${widget.issues.length} thing'
                      '${widget.issues.length == 1 ? '' : 's'} to look at. '
                      'Tap a term to see what the model wrote instead and fix '
                      'it. These are hints, not errors: a name can be '
                      'legitimately absent when a passage only refers to the '
                      'character indirectly.',
                      style: theme.textTheme.bodySmall,
                    ),
                  );
                }
                final GlossaryIssue issue = widget.issues[index - 1];
                final bool handled = _handled.contains(issue.zh);
                final TermVariant? best = issue.best;

                return ListTile(
                  enabled: !handled,
                  leading: Icon(
                    handled ? Icons.check_circle : _icon(issue.kind),
                    size: 20,
                    color: handled ? theme.colorScheme.primary : null,
                  ),
                  title: Text(issue.title),
                  subtitle: Text(
                    handled
                        ? 'Fixed. Re-run the check to confirm.'
                        : issue.chapter >= 0
                            ? '${issue.detail} First seen in chapter '
                                '${issue.chapter + 1}.'
                            : issue.detail,
                  ),
                  isThreeLine: true,
                  trailing: issue.kind == 'missing' && !handled
                      ? (best != null && best.confident
                          ? Icon(Icons.build_circle,
                              color: theme.colorScheme.primary)
                          : const Icon(Icons.chevron_right))
                      : null,
                  onTap: handled ? null : () => _open(issue),
                );
              },
            ),
    );
  }
}
