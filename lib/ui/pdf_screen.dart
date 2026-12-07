import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../core/native.dart';
import '../core/util.dart';
import '../models.dart';
import '../services/library.dart';
import '../services/pdf.dart';
import '../services/settings.dart';

class PdfScreen extends StatefulWidget {
  const PdfScreen({super.key, required this.meta});

  final BookMeta meta;

  @override
  State<PdfScreen> createState() => _PdfScreenState();
}

class _PdfScreenState extends State<PdfScreen> {
  PageController? _controller;
  int _pages = 0;
  int _page = 0;
  bool _loading = true;
  String _error = '';
  bool _bars = true;

  @override
  void initState() {
    super.initState();
    SettingsService.i.setLastBook(widget.meta.id);
    if (SettingsService.i.s.reader.keepAwake) {
      Native.keepScreenOn(true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    _controller?.dispose();
    PdfService.i.close();
    Native.keepScreenOn(false);
    widget.meta.lastPdfPage = _page;
    LibraryService.i.saveMeta(widget.meta);
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final double dpr = MediaQuery.of(context).devicePixelRatio;
      final double logical = MediaQuery.of(context).size.width;
      int width = (logical * (dpr > 2 ? 2 : dpr)).round();
      if (width < 600) width = 600;
      if (width > 1400) width = 1400;

      final int pages = await PdfService.i.open(AppDirs.pdfFile(widget.meta.id), width);
      if (!mounted) return;
      final int start = widget.meta.lastPdfPage.clamp(0, pages > 0 ? pages - 1 : 0).toInt();
      setState(() {
        _pages = pages;
        _page = start;
        _controller = PageController(initialPage: start);
        _loading = false;
      });
      PdfService.i.prefetch(start + 1);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'This PDF could not be opened.';
      });
    }
  }

  void _onPageChanged(int index) {
    setState(() => _page = index);
    widget.meta.lastPdfPage = index;
    LibraryService.i.saveMeta(widget.meta);
    PdfService.i.prefetch(index + 1);
    PdfService.i.prefetch(index - 1);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: _bars
          ? AppBar(
              title: Text(widget.meta.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            )
          : null,
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error.isNotEmpty
                ? Center(
                    child: Text(_error, style: const TextStyle(color: Colors.white70)),
                  )
                : Column(
                    children: <Widget>[
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onDoubleTap: () => setState(() => _bars = !_bars),
                          child: PageView.builder(
                            controller: _controller,
                            physics: const ClampingScrollPhysics(),
                            itemCount: _pages,
                            onPageChanged: _onPageChanged,
                            itemBuilder: (BuildContext ctx, int index) {
                              return FutureBuilder<Uint8List>(
                                future: PdfService.i.page(index),
                                builder: (BuildContext ctx, AsyncSnapshot<Uint8List> snap) {
                                  if (snap.connectionState != ConnectionState.done) {
                                    return const Center(child: CircularProgressIndicator());
                                  }
                                  final Uint8List? bytes = snap.data;
                                  if (snap.hasError || bytes == null || bytes.isEmpty) {
                                    return const Center(
                                      child: Text(
                                        'This page could not be rendered.',
                                        style: TextStyle(color: Colors.white70),
                                      ),
                                    );
                                  }
                                  return InteractiveViewer(
                                    maxScale: 4,
                                    child: Center(
                                      child: Image.memory(
                                        bytes,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
                        ),
                      ),
                      if (_bars)
                        Container(
                          color: Theme.of(context).colorScheme.surface,
                          padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Slider(
                                  value: _page.toDouble().clamp(0, (_pages - 1).toDouble()).toDouble(),
                                  min: 0,
                                  max: (_pages - 1).toDouble() < 1 ? 1 : (_pages - 1).toDouble(),
                                  onChanged: _pages > 1
                                      ? (double v) {
                                          final PageController? c = _controller;
                                          if (c != null && c.hasClients) {
                                            c.jumpToPage(v.round());
                                          }
                                        }
                                      : null,
                                ),
                              ),
                              Text('${_page + 1} / $_pages',
                                  style: Theme.of(context).textTheme.bodySmall),
                              const SizedBox(width: 8),
                            ],
                          ),
                        ),
                    ],
                  ),
      ),
    );
  }
}
