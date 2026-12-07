import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/util.dart';
import '../models.dart';
import '../services/tr_manager.dart';

/// Lets the user pick exactly which chapters a translation job covers.
/// Returns the chosen set, or null when the user backs out.
class ChapterSelectScreen extends StatefulWidget {
  const ChapterSelectScreen({
    super.key,
    required this.meta,
    required this.initial,
  });

  final BookMeta meta;

  /// Currently selected chapters. Empty means the whole book.
  final Set<int> initial;

  @override
  State<ChapterSelectScreen> createState() => _ChapterSelectScreenState();
}

class _ChapterSelectScreenState extends State<ChapterSelectScreen> {
  late Set<int> _selected;
  final TextEditingController _filter = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    // An empty stored selection means everything, so show it that way.
    _selected = widget.initial.isEmpty
        ? <int>{for (int i = 0; i < widget.meta.chapterCount; i++) i}
        : <int>{...widget.initial};
    _rebuildVisible();
    _recount();
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  int get _count => widget.meta.chapterCount;

  List<int> _visible = <int>[];
  int _selectedChars = 0;

  /// Recomputed only when the filter changes, not on every frame.
  void _rebuildVisible() {
    final List<int> out = <int>[];
    for (int i = 0; i < _count; i++) {
      if (_query.isEmpty ||
          widget.meta.chapterTitles[i].toLowerCase().contains(_query) ||
          '${i + 1}' == _query) {
        out.add(i);
      }
    }
    _visible = out;
  }

  /// Recomputed only when the selection changes.
  void _recount() {
    int n = 0;
    for (final int c in _selected) {
      if (c < widget.meta.chapterLens.length) n += widget.meta.chapterLens[c];
    }
    _selectedChars = n;
  }

  void _selectAll() => setState(() {
        _selected = <int>{for (int i = 0; i < _count; i++) i};
        _recount();
      });

  void _selectNone() => setState(() {
        _selected = <int>{};
        _recount();
      });

  void _invert() => setState(() {
        _selected = <int>{
          for (int i = 0; i < _count; i++)
            if (!_selected.contains(i)) i,
        };
        _recount();
      });

  void _selectUntranslated() {
    final TranslationManager m = TranslationManager.instance;
    setState(() {
      _selected = <int>{
        for (int i = 0; i < _count; i++)
          if (!m.chapterComplete(i)) i,
      };
      _recount();
    });
  }

  Future<void> _pickRange() async {
    final (int, int)? range = await showDialog<(int, int)>(
      context: context,
      builder: (BuildContext ctx) => _RangeDialog(count: _count),
    );
    if (range == null || !mounted) return;

    int a = range.$1;
    int b = range.$2;
    if (a > b) {
      final int swap = a;
      a = b;
      b = swap;
    }
    if (a < 0) a = 0;
    if (b > _count - 1) b = _count - 1;
    if (b < 0) return;

    setState(() {
      for (int i = a; i <= b; i++) {
        _selected.add(i);
      }
      _recount();
    });
  }

  void _save() {
    // Everything selected is stored as "whole book".
    Navigator.of(context).pop(_selected.length == _count ? <int>{} : _selected);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TranslationManager m = TranslationManager.instance;
    final List<int> visible = _visible;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose chapters'),
        actions: <Widget>[
          TextButton(
            onPressed: _selected.isEmpty ? null : _save,
            child: const Text('Save'),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(104),
          child: Column(
            children: <Widget>[
              SizedBox(
                height: 44,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: <Widget>[
                    ActionChip(label: const Text('All'), onPressed: _selectAll),
                    const SizedBox(width: 8),
                    ActionChip(label: const Text('None'), onPressed: _selectNone),
                    const SizedBox(width: 8),
                    ActionChip(label: const Text('Range…'), onPressed: _pickRange),
                    const SizedBox(width: 8),
                    ActionChip(
                      label: const Text('Not translated'),
                      onPressed: _selectUntranslated,
                    ),
                    const SizedBox(width: 8),
                    ActionChip(label: const Text('Invert'), onPressed: _invert),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: TextField(
                  controller: _filter,
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.filter_alt_outlined),
                    hintText: 'Filter chapters',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (String v) => setState(() {
                    _query = v.trim().toLowerCase();
                    _rebuildVisible();
                  }),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: BottomAppBar(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  _selected.isEmpty
                      ? 'Nothing selected'
                      : '${_selected.length} of $_count chapters · '
                          '${fmtInt(_selectedChars)} characters',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              FilledButton(
                onPressed: _selected.isEmpty ? null : _save,
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      ),
      body: ListView.builder(
        itemCount: visible.length,
        itemBuilder: (BuildContext ctx, int position) {
          final int index = visible[position];
          final bool complete = m.chapterComplete(index);
          final int done = m.chapterDoneCount(index);
          final int chunks = m.chapterChunkCount(index);
          final int chars =
              index < widget.meta.chapterLens.length ? widget.meta.chapterLens[index] : 0;

          return CheckboxListTile(
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _selected.contains(index),
            onChanged: (bool? v) {
              setState(() {
                if (v == true) {
                  _selected.add(index);
                } else {
                  _selected.remove(index);
                }
                _recount();
              });
            },
            title: Text(
              '${index + 1}. ${widget.meta.chapterTitles[index]}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              complete
                  ? '${fmtInt(chars)} chars · already translated'
                  : chunks > 0 && done > 0
                      ? '${fmtInt(chars)} chars · $done of $chunks chunks done'
                      : '${fmtInt(chars)} chars',
              style: complete
                  ? theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary)
                  : theme.textTheme.bodySmall,
            ),
          );
        },
      ),
    );
  }
}

/// Asks for a first and last chapter number.
///
/// This is a widget rather than an inline `showDialog` builder so the two
/// controllers are disposed by the framework when the route unmounts. Disposing
/// them right after the `await` returns happens while the dialog is still
/// animating away, which crashes the fields.
class _RangeDialog extends StatefulWidget {
  const _RangeDialog({required this.count});

  final int count;

  @override
  State<_RangeDialog> createState() => _RangeDialogState();
}

class _RangeDialogState extends State<_RangeDialog> {
  late final TextEditingController _from;
  late final TextEditingController _to;

  @override
  void initState() {
    super.initState();
    _from = TextEditingController();
    _to = TextEditingController();
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  void _submit() {
    final int a = (int.tryParse(_from.text.trim()) ?? 1) - 1;
    final int b = (int.tryParse(_to.text.trim()) ?? widget.count) - 1;
    Navigator.of(context).pop((a, b));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Select a range'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            'Chapter numbers from 1 to ${widget.count}.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _from,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                  ],
                  decoration: const InputDecoration(
                    labelText: 'From',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _to,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                  ],
                  decoration: const InputDecoration(
                    labelText: 'To',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Add')),
      ],
    );
  }
}
