import 'package:flutter/material.dart';

import '../core/util.dart';
import '../models.dart';
import '../services/export.dart';
import '../services/settings.dart';
import '../services/tr_manager.dart';
import 'chapter_select_screen.dart';
import 'common.dart';
import 'glossary_screen.dart';
import 'settings_screen.dart';

class TranslationScreen extends StatefulWidget {
  const TranslationScreen({super.key, required this.meta});

  final BookMeta meta;

  @override
  State<TranslationScreen> createState() => _TranslationScreenState();
}

class _TranslationScreenState extends State<TranslationScreen> {
  final TranslationManager _m = TranslationManager.instance;
  bool _loading = true;
  bool _otherBook = false;
  bool _loadInFlight = false;
  String _loadError = '';
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _m.addListener(_onChange);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _m.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    if (_otherBook && _loadError.isEmpty && !_m.busy) _load();
  }

  Future<void> _load() async {
    if (_loadInFlight) return;
    _loadInFlight = true;
    String error = '';
    try {
      if (_m.bookId != widget.meta.id) await _m.settle();
      await _m.load(widget.meta);
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    } finally {
      _loadInFlight = false;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _loadError = _ours ? '' : error;
      _otherBook = !_ours;
    });
  }

  void _retry() {
    setState(() {
      _loading = true;
      _loadError = '';
    });
    _load();
  }

  bool get _ours => _m.bookId == widget.meta.id && _m.book != null;

  bool _guard() {
    if (_ours) return true;
    setState(() => _otherBook = true);
    if (!_m.busy) _load();
    return false;
  }

  bool get _configured {
    final AppSettings s = SettingsService.i.s;
    final ProviderSettings p = s.active;
    if (p.apiKey.trim().isEmpty) return false;
    if (p.baseUrl.trim().isEmpty) return false;
    if (s.provider != TrProviderKind.google && p.model.trim().isEmpty) return false;
    return true;
  }

  Future<void> _start() async {
    if (!_configured) {
      final bool go = await confirm(
        context,
        title: 'Translation not set up',
        message: 'Add your provider URL, API key and model in Settings first.',
        okLabel: 'Open settings',
      );
      if (go && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
        );
        if (mounted) setState(() {});
      }
      return;
    }
    if (!mounted || !_guard()) return;
    final BookMeta? book = _m.book;
    if (book == null || book.chapterCount == 0) {
      snack(context, 'This book has no chapters to translate.');
      return;
    }
    if (_m.busy) {
      snack(context, 'Translation is busy. Try again in a moment.');
      return;
    }
    await _m.start();
  }

  Future<void> _export(bool partial) async {
    setState(() => _exporting = true);
    try {
      final String path = await ExportService.exportTranslation(widget.meta, partial: partial);
      if (mounted) snack(context, 'Saved to $path');
    } catch (e) {
      if (mounted) snack(context, e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _editScope() async {
    if (!_guard()) return;
    if (_m.isRunning || _m.busy) {
      snack(context, 'Pause the job before changing which chapters it covers.');
      return;
    }
    final Set<int>? picked = await Navigator.of(context).push<Set<int>>(
      MaterialPageRoute<Set<int>>(
        builder: (_) => ChapterSelectScreen(
          meta: widget.meta,
          initial: _m.state.selection,
        ),
      ),
    );
    if (picked == null || !mounted || !_guard()) return;
    await _m.setSelection(picked);
    if (mounted) setState(() {});
  }

  Future<void> _redoFlagged() async {
    if (!_guard()) return;
    if (_m.busy) {
      snack(context, 'Translation is busy. Try again in a moment.');
      return;
    }
    await _m.redoFlagged();
    if (!mounted) return;
    await _start();
  }

  Future<void> _reset() async {
    final bool ok = await confirm(
      context,
      title: 'Start over?',
      message: 'Every translated chunk for this book will be deleted. '
          'The glossary is kept. This cannot be undone.',
      okLabel: 'Delete and reset',
      destructive: true,
    );
    if (!ok || !mounted || !_guard()) return;
    bool cleared = false;
    try {
      cleared = await _m.reset();
    } catch (e) {
      if (mounted) snack(context, 'Reset failed: ${e.toString().replaceFirst('Exception: ', '')}');
      return;
    }
    if (!mounted) return;
    snack(
      context,
      cleared ? 'Translation progress cleared' : 'Translation is busy. Nothing was deleted.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Translate')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_otherBook) {
      final bool otherRunning = _m.isRunning && _m.bookId != widget.meta.id;
      return Scaffold(
        appBar: AppBar(title: const Text('Translate')),
        body: Center(
          child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            EmptyState(
              icon: _loadError.isNotEmpty ? Icons.error_outline : Icons.hourglass_bottom,
              title: _loadError.isNotEmpty
                  ? 'Could not open this book'
                  : otherRunning
                      ? 'Another translation is running'
                      : 'Translation is busy',
              message: _loadError.isNotEmpty
                  ? _loadError
                  : otherRunning
                      ? 'NVT translates one book at a time. Pause or stop the job for '
                          '"${_m.book?.title ?? 'the other book'}" first. This screen '
                          'opens by itself when it ends.'
                      : 'Another task is still saving. This screen opens by itself '
                          'when it is done.',
            ),
            FilledButton(onPressed: _retry, child: const Text('Try again')),
            const SizedBox(height: 24),
          ],
            ),
          ),
        ),
      );
    }

    final AppSettings s = SettingsService.i.s;
    final double fraction = _m.fraction;
    final int percent = (fraction * 100).round();
    final bool running = _m.isRunning;

    final bool anyDone = _m.charsDone > 0;
    final bool anyOnDisk = _m.state.doneCharsAll > 0;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.meta.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: <Widget>[
          IconButton(
            tooltip: 'Glossary',
            icon: const Icon(Icons.menu_book_outlined),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => GlossaryScreen(meta: widget.meta)),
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
      body: CustomScrollView(
        slivers: <Widget>[
          SliverList(
            delegate: SliverChildListDelegate(<Widget>[
          if (_m.state.status == TrStatus.error && _m.state.lastError.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Translation stopped',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _m.state.lastError,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonal(
                      onPressed: _start,
                      child: const Text('Resume'),
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: InkWell(
              onTap: _editScope,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.playlist_add_check,
                        size: 20, color: theme.colorScheme.primary),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            _m.wholeBook
                                ? 'Translating the whole book'
                                : 'Translating ${_m.targets.length} of '
                                    '${widget.meta.chapterCount} chapters',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${fmtInt(_m.totalChars)} characters in scope'
                            '${_m.wholeBook ? '' : ' · ${_scopeSummary()}'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: _editScope,
                      child: const Text('Change'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text('$percent%', style: theme.textTheme.headlineMedium),
                    Text(
                      _statusLabel(_m.state.status),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 8,
                  ),
                ),
                const SizedBox(height: 8),
                if (_m.currentInfo.isNotEmpty)
                  Text(_m.currentInfo, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Wrap(
                  spacing: 26,
                  runSpacing: 14,
                  children: <Widget>[
                    StatTile(
                      label: 'Characters',
                      value: '${fmtInt(_m.charsDone)} / ${fmtInt(_m.totalChars)}',
                    ),
                    StatTile(
                      label: 'Chapters',
                      value: '${_completedChapters()} / ${_m.targets.length}',
                    ),
                    StatTile(
                      label: 'Time left',
                      value: running || _m.etaMillis > 0
                          ? fmtDuration(_m.etaMillis)
                          : '--',
                    ),
                    StatTile(label: 'Time used', value: fmtDuration(_m.state.msSpent)),
                    StatTile(
                      label: 'Tokens in',
                      value: s.provider == TrProviderKind.google
                          ? '—'
                          : fmtInt(_m.state.tokensIn),
                    ),
                    StatTile(
                      label: 'Tokens out',
                      value: s.provider == TrProviderKind.google
                          ? '—'
                          : fmtInt(_m.state.tokensOut),
                    ),
                    StatTile(label: 'Provider', value: providerLabel(s.provider)),
                    StatTile(
                      label: 'Glossary',
                      value: '${_m.glossary.terms.length} terms',
                    ),
                    if (_m.state.suspect.isNotEmpty)
                      StatTile(
                        label: 'Flagged',
                        value: '${_m.state.suspect.length} chunks',
                      ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: <Widget>[
                if (!running)
                  FilledButton.icon(
                    icon: const Icon(Icons.play_arrow),
                    label: Text(anyDone ? 'Resume' : 'Start'),
                    onPressed: _m.busy ? null : _start,
                  ),
                if (running)
                  FilledButton.icon(
                    icon: const Icon(Icons.pause),
                    label: const Text('Pause'),
                    onPressed: _m.pause,
                  ),
                if (running)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                    onPressed: _m.stop,
                  ),
                OutlinedButton.icon(
                  icon: _exporting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_outlined),
                  label: Text(percent >= 100 ? 'Export' : 'Export partial'),
                  onPressed:
                      _exporting || !anyOnDisk ? null : () => _export(percent < 100),
                ),
                if (_m.state.suspect.isNotEmpty && !running)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.replay),
                    label: Text('Redo ${_m.state.suspect.length} flagged'),
                    onPressed: _redoFlagged,
                  ),
                TextButton.icon(
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Reset'),
                  onPressed: running || _m.busy ? null : _reset,
                ),
              ],
            ),
          ),
          if (_m.state.tokensIn > 5000 && _m.state.tokensOut > _m.state.tokensIn * 3)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Tokens out are ${(_m.state.tokensOut / _m.state.tokensIn).toStringAsFixed(1)}x '
                'tokens in. A translation should be close to 1x, so the model is '
                'most likely thinking at length, or running on. Pause, then in '
                'Settings set Thinking to Off (reasoning models) or Prompt style '
                'to Plain (small translation models).',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onTertiaryContainer,
                ),
              ),
            ),
          if (_m.state.suspect.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Flagged chunks were blocked by a content filter, cut off, repeated, far too short or left '
                'in Chinese, even after being retried in smaller pieces. They are '
                'saved, so nothing is lost. Lower Characters per chunk, or set '
                'Prompt style to Plain for small translation models, then redo them.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (!running && !anyOnDisk)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Text(
                'Translation runs chunk by chunk and every finished chunk is written to '
                'storage immediately, so you can pause, close the screen or lose the '
                'network and pick up exactly where you left off.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
              const SectionHeader('Chapters'),
            ]),
          ),

          SliverList.builder(
            itemCount: widget.meta.chapterCount,
            itemBuilder: (BuildContext ctx, int index) {
            final int done = _m.chapterDoneCount(index);
            final int total = _m.chapterChunkCount(index);
            final bool complete = _m.chapterComplete(index);
            final bool active = _m.isRunning && _m.currentChapter == index;
            final bool inScope = _m.isSelected(index);
            return ListTile(
              dense: true,
              enabled: inScope,
              leading: Icon(
                !inScope
                    ? Icons.remove_circle_outline
                    : complete
                        ? Icons.check_circle
                        : active
                            ? Icons.sync
                            : Icons.radio_button_unchecked,
                size: 20,
                color: complete && inScope
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline,
              ),
              title: Text(
                '${index + 1}. ${widget.meta.chapterTitles[index]}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                !inScope
                    ? complete
                        ? 'skipped · already translated'
                        : 'skipped'
                    : total == 0
                        ? 'not started'
                        : complete
                            ? 'done'
                            : '$done of $total chunks',
              ),
            );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  int _completedChapters() {
    int n = 0;
    for (final int i in _m.targets) {
      if (_m.chapterComplete(i)) n++;
    }
    return n;
  }

  String _scopeSummary() {
    final List<int> list = _m.targets;
    if (list.isEmpty) return '';
    final List<String> parts = <String>[];
    int runStart = list.first;
    int previous = list.first;
    for (int i = 1; i <= list.length; i++) {
      final bool end = i == list.length;
      final int current = end ? -99 : list[i];
      if (end || current != previous + 1) {
        parts.add(runStart == previous
            ? '${runStart + 1}'
            : '${runStart + 1}-${previous + 1}');
        if (!end) runStart = current;
      }
      previous = current;
      if (parts.length >= 4) break;
    }
    final String joined = parts.join(', ');
    return 'ch. $joined${parts.length >= 4 ? '…' : ''}';
  }

  String _statusLabel(TrStatus status) {
    switch (status) {
      case TrStatus.idle:
        return 'Ready';
      case TrStatus.running:
        return 'Translating';
      case TrStatus.paused:
        return 'Paused';
      case TrStatus.error:
        return 'Stopped';
      case TrStatus.done:
        return 'Complete';
    }
  }
}
