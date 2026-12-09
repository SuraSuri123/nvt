import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/util.dart';

class PageLayout {
  const PageLayout(this.starts, this.linesPerPage);

  final List<int> starts;
  final int linesPerPage;
}

class PaginationCache {
  PaginationCache._();

  static final Map<String, PageLayout> _map = <String, PageLayout>{};
  static final List<String> _order = <String>[];
  static const int _limit = 8;

  static PageLayout? get(String key) {
    final PageLayout? hit = _map[key];
    if (hit == null) return null;
    _order.remove(key);
    _order.add(key);
    return hit;
  }

  static void put(String key, PageLayout value) {
    _map[key] = value;
    _order.remove(key);
    _order.add(key);
    while (_order.length > _limit) {
      _map.remove(_order.removeAt(0));
    }
  }

  static void clearBook(String bookId) {
    final String prefix = '$bookId|';
    _map.removeWhere((String k, PageLayout v) => k.startsWith(prefix));
    _order.removeWhere((String k) => k.startsWith(prefix));
  }
}

class Paginator {
  Paginator({
    required this.text,
    required this.style,
    required this.strut,
    required this.width,
    required this.height,
  });

  final String text;
  final TextStyle style;
  final StrutStyle strut;
  final double width;
  final double height;

  final List<int> starts = <int>[0];
  int linesPerPage = 1;

  int get pageCount => starts.length;

  PageLayout get layout => PageLayout(List<int>.of(starts), linesPerPage);

  void adopt(PageLayout cached) {
    starts
      ..clear()
      ..addAll(cached.starts);
    if (starts.isEmpty) starts.add(0);
    linesPerPage = cached.linesPerPage < 1 ? 1 : cached.linesPerPage;
  }

  void run() {
    starts
      ..clear()
      ..add(0);
    linesPerPage = 1;
    if (text.isEmpty || width <= 0 || height <= 0) return;

    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      strutStyle: strut,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);

    try {
      final List<ui.LineMetrics> metrics = painter.computeLineMetrics();
      if (metrics.isEmpty) return;

      double lineHeight = metrics.first.height;
      if (lineHeight <= 0) lineHeight = painter.preferredLineHeight;
      if (lineHeight <= 0) return;

      int perPage = (height / lineHeight).floor();
      if (perPage < 1) perPage = 1;
      linesPerPage = perPage;

      for (int line = perPage; line < metrics.length; line += perPage) {
        final ui.LineMetrics m = metrics[line];
        final double y = m.baseline - m.ascent + (m.height / 2);
        int offset = painter.getPositionForOffset(Offset(0, y)).offset;
        offset = safeCut(text, offset);
        if (offset <= starts.last) offset = starts.last + 1;
        if (offset >= text.length) break;
        starts.add(offset);
      }
    } finally {
      painter.dispose();
    }
  }

  String pageText(int index) {
    if (index < 0 || index >= starts.length) return '';
    int start = starts[index];
    final int end = index + 1 < starts.length ? starts[index + 1] : text.length;
    while (start < end && text.codeUnitAt(start) == 0x0A) {
      start++;
    }
    if (start >= end) return '';
    return text.substring(start, end);
  }

  int pageForOffset(int offset) {
    if (offset <= 0) return 0;
    for (int i = starts.length - 1; i >= 0; i--) {
      if (starts[i] <= offset) return i;
    }
    return 0;
  }
}
