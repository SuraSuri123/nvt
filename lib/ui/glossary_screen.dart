import 'package:flutter/material.dart';

import '../core/native.dart';
import '../models.dart';
import '../services/glossary_tools.dart';
import '../services/library.dart';
import '../services/tr_manager.dart';
import 'common.dart';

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

class _GlossaryScreenState extends State<GlossaryScreen> {
  final TranslationManager _m = TranslationManager.instance;
  final TextEditingController _filter = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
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

  // ------------------------------------------------------------- add / edit

  Future<void> _edit({GlossaryTerm? existing}) async {
    final GlossaryTerm? result = await showDialog<GlossaryTerm>(
      context: context,
      builder: (BuildContext ctx) => _TermDialog(existing: existing),
    );
    if (result == null || !mounted) return;
    if (result.zh.isEmpty || result.en.isEmpty) return;

    final String? previousEn = existing?.en;
    _g.terms[result.zh] = result;
    await _m.saveGlossary();
    if (!mounted) return;
    setState(() {});

    if (previousEn != null && previousEn != result.en) {
      await _offerRewrite(previousEn, result.en);
    }
  }

  /// Editing a name only changes what future chunks are told, so offer to fix
  /// the chapters that are already translated.
  Future<void> _offerRewrite(String oldEn, String newEn) async {
    final int chunks = _translatedChunks;
    if (chunks == 0) return;
    if (_m.isRunning) {
      snack(context, 'Renamed. Pause the job to also update finished chapters.');
      return;
    }

    final bool ok = await confirm(
      context,
      title: 'Update finished chapters?',
      message: '"$oldEn" was changed to "$newEn". '
          'Rewrite it in the $chunks chunk${chunks == 1 ? '' : 's'} already '
          'translated so the whole book matches?',
      okLabel: 'Rewrite',
    );
    if (!ok || !mounted) return;

    int changed = 0;
    try {
      changed = await runWithProgress<int>(
        context,
        'Updating translations',
        (void Function(String) report) => GlossaryTools.renameInTranslations(
          bookId: widget.meta.id,
          meta: widget.meta,
          state: _m.state,
          oldEn: oldEn,
          newEn: newEn,
          progress: report,
        ),
      );
    } catch (e) {
      if (mounted) snack(context, 'Could not update translations: $e');
      return;
    }
    if (!mounted) return;
    snack(context, changed == 0
        ? 'No finished chunk contained that name.'
        : 'Updated $changed chunk${changed == 1 ? '' : 's'}.');
  }

  // ----------------------------------------------------------------- merge

  Future<void> _merge(GlossaryTerm source) async {
    final GlossaryTerm? target = await Navigator.of(context).push<GlossaryTerm>(
      MaterialPageRoute<GlossaryTerm>(
        builder: (_) => _MergeTargetScreen(glossary: _g, source: source),
      ),
    );
    if (target == null || !mounted) return;
    if (target.zh == source.zh) return;

    final String oldEn = source.en;

    // Every Chinese form the source covered now points at the target.
    for (final String form in source.forms) {
      if (form != target.zh && !target.aliases.contains(form)) {
        target.aliases.add(form);
      }
    }
    _g.terms.remove(source.zh);
    await _m.saveGlossary();
    if (!mounted) return;
    setState(() {});
    snack(context, '${source.zh} merged into ${target.en}');

    if (oldEn != target.en) {
      await _offerRewrite(oldEn, target.en);
    }
  }

  // -------------------------------------------------------- import / export

  Future<void> _export() async {
    try {
      final String path = await GlossaryTools.export(widget.meta, _g);
      if (mounted) snack(context, 'Saved to $path');
    } catch (e) {
      if (mounted) snack(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _import() async {
    PickedFile? picked;
    try {
      picked = await Native.pickFile();
    } catch (_) {
      if (mounted) snack(context, 'Could not open the file picker.');
      return;
    }
    if (picked == null || !mounted) return;

    List<GlossaryTerm> incoming;
    try {
      incoming = await GlossaryTools.readFile(picked.path);
    } catch (e) {
      if (mounted) snack(context, e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    if (!mounted) return;

    final String? mode = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('Import ${incoming.length} terms'),
        content: const Text(
          'Keep mine wins on any conflict, which protects spellings already '
          'used in finished chapters. Overwrite replaces them with the '
          'imported spelling.',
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

    final (int, int) counts =
        GlossaryTools.merge(_g, incoming, overwrite: mode == 'overwrite');
    await _m.saveGlossary();
    if (!mounted) return;
    setState(() {});
    snack(context, '${counts.$1} added, ${counts.$2} updated');
  }

  // ------------------------------------------------------------- consistency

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
  }

  // ------------------------------------------------------------------- build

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
                case 'import':
                  _import();
                  break;
                case 'export':
                  _export();
                  break;
              }
            },
            itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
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
                return ListTile(
                  dense: true,
                  title: Text('${t.zh}  →  ${t.en}'),
                  subtitle: Text(
                    t.aliases.isEmpty
                        ? t.category
                        : '${t.category} · also ${t.aliases.join(', ')}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.aliases.isEmpty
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

  Future<void> _delete(GlossaryTerm t) async {
    _g.terms.remove(t.zh);
    await _m.saveGlossary();
    if (mounted) setState(() {});
  }
}

// --------------------------------------------------------------- term dialog

/// Add or edit one term.
///
/// A widget rather than an inline builder so its controllers are disposed by
/// the framework when the route unmounts, not while it is animating away.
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
  late String _category;

  @override
  void initState() {
    super.initState();
    _zh = TextEditingController(text: widget.existing?.zh ?? '');
    _en = TextEditingController(text: widget.existing?.en ?? '');
    _aliases = TextEditingController(
      text: (widget.existing?.aliases ?? <String>[]).join(', '),
    );
    final String initial = widget.existing?.category ?? 'name';
    _category = _categories.contains(initial) ? initial : 'other';
  }

  @override
  void dispose() {
    _zh.dispose();
    _en.dispose();
    _aliases.dispose();
    super.dispose();
  }

  void _submit() {
    final String zh = _zh.text.trim();
    final List<String> aliases = _aliases.text
        .split(RegExp(r'[,，\n]'))
        .map((String s) => s.trim())
        .where((String s) => s.isNotEmpty && s != zh)
        .toList();
    Navigator.of(context).pop(
      GlossaryTerm(
        zh: zh,
        en: _en.text.trim(),
        category: _category,
        aliases: aliases,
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

// -------------------------------------------------------------- merge picker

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

// ------------------------------------------------------------- issues screen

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

  /// Chinese keys already dealt with in this session, so rows can be greyed
  /// out without paying for another full scan.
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

  // -------------------------------------------------------------- one fix

  /// Rewrites [wrongForm] to the glossary spelling everywhere, and remembers
  /// it so later chapters are corrected without another scan.
  Future<void> _normalize(GlossaryIssue issue, String wrongForm) async {
    final GlossaryTerm? term = _m.glossary.terms[issue.zh];
    if (term == null) return;
    if (_m.isRunning) {
      snack(context, 'Pause the translation job first.');
      return;
    }

    if (!term.badForms.contains(wrongForm)) term.badForms.add(wrongForm);
    await _m.saveGlossary();
    if (!mounted) return;

    int changed = 0;
    try {
      changed = await runWithProgress<int>(
        context,
        'Replacing "$wrongForm"',
        (void Function(String) report) => GlossaryTools.renameInTranslations(
          bookId: widget.meta.id,
          meta: widget.meta,
          state: _m.state,
          oldEn: wrongForm,
          newEn: term.en,
          progress: report,
        ),
      );
    } catch (e) {
      if (mounted) snack(context, 'Could not rewrite: $e');
      return;
    }
    if (!mounted) return;
    setState(() => _handled.add(issue.zh));
    snack(context, 'Replaced in $changed chunk${changed == 1 ? '' : 's'}. '
        'Later chapters will be corrected automatically.');
  }

  /// Keeps the model's spelling instead, and brings the rest of the book to it.
  Future<void> _adopt(GlossaryIssue issue, String variant) async {
    final GlossaryTerm? term = _m.glossary.terms[issue.zh];
    if (term == null) return;
    if (_m.isRunning) {
      snack(context, 'Pause the translation job first.');
      return;
    }

    final String oldEn = term.en;
    term.en = variant;
    term.badForms.remove(variant);
    if (!term.badForms.contains(oldEn)) term.badForms.add(oldEn);
    await _m.saveGlossary();
    if (!mounted) return;

    int changed = 0;
    try {
      changed = await runWithProgress<int>(
        context,
        'Switching to "$variant"',
        (void Function(String) report) => GlossaryTools.renameInTranslations(
          bookId: widget.meta.id,
          meta: widget.meta,
          state: _m.state,
          oldEn: oldEn,
          newEn: variant,
          progress: report,
        ),
      );
    } catch (e) {
      if (mounted) snack(context, 'Could not rewrite: $e');
      return;
    }
    if (!mounted) return;
    setState(() => _handled.add(issue.zh));
    snack(context, '${issue.zh} is now "$variant". '
        'Updated $changed chunk${changed == 1 ? '' : 's'}.');
  }

  // ------------------------------------------------------------- bulk fix

  Future<void> _fixAll() async {
    final List<GlossaryIssue> batch = _fixable;
    if (batch.isEmpty) return;
    if (_m.isRunning) {
      snack(context, 'Pause the translation job first.');
      return;
    }

    final bool ok = await confirm(
      context,
      title: 'Fix ${batch.length} terms?',
      message: 'Each confident replacement is rewritten to the glossary '
          'spelling across every finished chunk, and remembered so later '
          'chapters stay correct. Whole words only.',
      okLabel: 'Fix all',
    );
    if (!ok || !mounted) return;

    // Record every wrong spelling first so one save covers the batch.
    for (final GlossaryIssue issue in batch) {
      final TermVariant? v = issue.best;
      final GlossaryTerm? term = _m.glossary.terms[issue.zh];
      if (v == null || term == null) continue;
      if (!term.badForms.contains(v.text)) term.badForms.add(v.text);
    }
    await _m.saveGlossary();
    if (!mounted) return;

    int totalChunks = 0;
    int done = 0;
    try {
      totalChunks = await runWithProgress<int>(
        context,
        'Fixing ${batch.length} terms',
        (void Function(String) report) async {
          int sum = 0;
          for (final GlossaryIssue issue in batch) {
            final TermVariant? v = issue.best;
            final GlossaryTerm? term = _m.glossary.terms[issue.zh];
            if (v == null || term == null) continue;
            done++;
            report('$done of ${batch.length}: ${v.text} → ${term.en}');
            sum += await GlossaryTools.renameInTranslations(
              bookId: widget.meta.id,
              meta: widget.meta,
              state: _m.state,
              oldEn: v.text,
              newEn: term.en,
            );
          }
          return sum;
        },
      );
    } catch (e) {
      if (mounted) snack(context, 'Stopped early: $e');
      return;
    }
    if (!mounted) return;
    setState(() {
      for (final GlossaryIssue issue in batch) {
        _handled.add(issue.zh);
      }
    });
    snack(context, 'Fixed ${batch.length} terms across $totalChunks chunks.');
  }

  // --------------------------------------------------------------- detail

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

  // ---------------------------------------------------------------- build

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
