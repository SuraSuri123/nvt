import 'package:flutter/material.dart';

import '../core/util.dart';
import '../models.dart';
import '../services/library.dart';
import 'common.dart';

class _Hit {
  const _Hit(this.chapter, this.offset, this.preview);

  final int chapter;
  final int offset;
  final String preview;
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, required this.meta});

  final BookMeta meta;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final List<_Hit> _hits = <_Hit>[];
  bool _running = false;
  bool _cancel = false;
  String _status = '';

  static const int _maxHits = 200;

  @override
  void dispose() {
    _cancel = true;
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final String query = _controller.text.trim();
    if (query.isEmpty) return;
    setState(() {
      _running = true;
      _cancel = false;
      _hits.clear();
      _status = 'Searching…';
    });

    // Case folding only matters when the query has Latin letters. Chinese
    // queries skip it, which avoids copying every chapter just to lowercase it.
    final bool foldCase = RegExp(r'[A-Za-z]').hasMatch(query);
    final String needle = foldCase ? query.toLowerCase() : query;

    for (int chapter = 0; chapter < widget.meta.chapterCount; chapter++) {
      if (_cancel || !mounted) return;
      if (chapter % 8 == 0) {
        setState(() => _status = 'Searching chapter ${chapter + 1} of ${widget.meta.chapterCount}…');
        await Future<void>.delayed(Duration.zero);
      }
      final String text = await LibraryService.i.readChapter(widget.meta.id, chapter);
      if (text.isEmpty) continue;
      final String haystack = foldCase ? text.toLowerCase() : text;
      int from = 0;
      while (true) {
        final int at = haystack.indexOf(needle, from);
        if (at < 0) break;
        final int start = at - 30 < 0 ? 0 : at - 30;
        final int end = at + needle.length + 40 > text.length
            ? text.length
            : at + needle.length + 40;
        _hits.add(_Hit(
          chapter,
          at,
          text.substring(safeCut(text, start), safeCut(text, end)).replaceAll('\n', ' ').trim(),
        ));
        from = at + needle.length;
        if (_hits.length >= _maxHits) break;
      }
      if (_hits.length >= _maxHits) break;
    }

    if (!mounted) return;
    setState(() {
      _running = false;
      _status = _hits.isEmpty
          ? 'No matches found.'
          : '${_hits.length}${_hits.length >= _maxHits ? '+' : ''} matches';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Find in book'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: TextField(
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search text',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: _running ? null : _search,
                ),
              ),
            ),
          ),
        ),
      ),
      body: Column(
        children: <Widget>[
          if (_running) const LinearProgressIndicator(minHeight: 2),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_status, style: Theme.of(context).textTheme.bodySmall),
              ),
            ),
          Expanded(
            child: _hits.isEmpty && !_running
                ? const EmptyState(
                    icon: Icons.search,
                    title: 'Search this book',
                    message: 'Type a word or phrase and tap the search icon.',
                  )
                : ListView.separated(
                    itemCount: _hits.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (BuildContext ctx, int index) {
                      final _Hit hit = _hits[index];
                      return ListTile(
                        dense: true,
                        title: Text(
                          hit.preview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          hit.chapter < widget.meta.chapterCount
                              ? widget.meta.chapterTitles[hit.chapter]
                              : 'Chapter ${hit.chapter + 1}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.of(context).pop((hit.chapter, hit.offset)),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
