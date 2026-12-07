import 'dart:typed_data';

import '../core/native.dart';

/// Keeps one PDF open at a time and caches a few rendered pages.
class PdfService {
  PdfService._();

  static final PdfService i = PdfService._();

  String _openPath = '';
  int _pageCount = 0;
  int _width = 900;

  final Map<int, Uint8List> _cache = <int, Uint8List>{};
  final List<int> _order = <int>[];
  static const int _limit = 5;

  int get pageCount => _pageCount;

  Future<int> open(String path, int width) async {
    if (_openPath == path && _pageCount > 0 && _width == width) {
      return _pageCount;
    }
    if (_openPath.isNotEmpty) {
      await close();
    }
    _width = width;
    _pageCount = await Native.pdfOpen(path);
    _openPath = path;
    return _pageCount;
  }

  Future<Uint8List> page(int index) async {
    final Uint8List? cached = _cache[index];
    if (cached != null) {
      _order.remove(index);
      _order.add(index);
      return cached;
    }
    final Uint8List bytes = await Native.pdfPage(index, _width);
    _cache[index] = bytes;
    _order.add(index);
    while (_order.length > _limit) {
      final int oldest = _order.removeAt(0);
      _cache.remove(oldest);
    }
    return bytes;
  }

  void prefetch(int index) {
    if (index < 0 || index >= _pageCount) return;
    if (_cache.containsKey(index)) return;
    page(index).catchError((Object _) => Uint8List(0));
  }

  Future<void> close() async {
    _cache.clear();
    _order.clear();
    _pageCount = 0;
    _openPath = '';
    try {
      await Native.pdfClose();
    } catch (_) {
      // Ignore.
    }
  }
}
