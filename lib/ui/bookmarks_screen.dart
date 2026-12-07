import 'package:flutter/material.dart';

import '../core/util.dart';
import '../models.dart';
import '../services/library.dart';
import 'common.dart';

class BookmarksScreen extends StatefulWidget {
  const BookmarksScreen({super.key, required this.meta});

  final BookMeta meta;

  @override
  State<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends State<BookmarksScreen> {
  @override
  Widget build(BuildContext context) {
    final List<Bookmark> items = widget.meta.bookmarks.reversed.toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Bookmarks')),
      body: items.isEmpty
          ? const EmptyState(
              icon: Icons.bookmark_border,
              title: 'No bookmarks yet',
              message: 'Open the reader menu and choose Add bookmark to save your place.',
            )
          : ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (BuildContext ctx, int index) {
                final Bookmark b = items[index];
                final String chapterTitle =
                    b.chapter < widget.meta.chapterCount
                        ? widget.meta.chapterTitles[b.chapter]
                        : 'Chapter ${b.chapter + 1}';
                return ListTile(
                  title: Text(
                    b.note.isEmpty ? chapterTitle : b.note,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${b.note.isEmpty ? '' : '$chapterTitle · '}'
                    'position ${fmtInt(b.offset)} · ${relTime(b.createdAt)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      widget.meta.bookmarks.remove(b);
                      await LibraryService.i.saveMeta(widget.meta);
                      if (mounted) setState(() {});
                    },
                  ),
                  onTap: () => Navigator.of(context).pop(b),
                );
              },
            ),
    );
  }
}
