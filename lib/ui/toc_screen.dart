import 'package:flutter/material.dart';

import '../models.dart';

class TocScreen extends StatefulWidget {
  const TocScreen({super.key, required this.meta, required this.current});

  final BookMeta meta;
  final int current;

  @override
  State<TocScreen> createState() => _TocScreenState();
}

class _TocScreenState extends State<TocScreen> {
  final TextEditingController _filter = TextEditingController();
  late ScrollController _scroll;
  String _query = '';

  @override
  void initState() {
    super.initState();
    final double offset = (widget.current * 56.0) - 200;
    _scroll = ScrollController(initialScrollOffset: offset > 0 ? offset : 0);
  }

  @override
  void dispose() {
    _filter.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final List<int> indexes = <int>[];
    for (int i = 0; i < widget.meta.chapterCount; i++) {
      if (_query.isEmpty ||
          widget.meta.chapterTitles[i].toLowerCase().contains(_query)) {
        indexes.add(i);
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Contents'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TextField(
              controller: _filter,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.filter_alt_outlined),
                hintText: 'Filter chapters',
                border: OutlineInputBorder(),
              ),
              onChanged: (String v) => setState(() => _query = v.trim().toLowerCase()),
            ),
          ),
        ),
      ),
      body: ListView.builder(
        controller: _scroll,
        itemCount: indexes.length,
        itemBuilder: (BuildContext ctx, int position) {
          final int index = indexes[position];
          final bool active = index == widget.current;
          return ListTile(
            dense: true,
            selected: active,
            leading: SizedBox(
              width: 42,
              child: Text(
                '${index + 1}',
                textAlign: TextAlign.end,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ),
            title: Text(
              widget.meta.chapterTitles[index],
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => Navigator.of(context).pop(index),
          );
        },
      ),
    );
  }
}
