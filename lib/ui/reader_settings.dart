import 'package:flutter/material.dart';

import '../core/native.dart';
import '../models.dart';
import '../services/settings.dart';

Future<void> showReaderSettings(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext ctx) => const _ReaderSettingsSheet(),
  );
}

class _ReaderSettingsSheet extends StatefulWidget {
  const _ReaderSettingsSheet();

  @override
  State<_ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<_ReaderSettingsSheet> {
  ReaderSettings get r => SettingsService.i.s.reader;

  void _apply(VoidCallback change) {
    setState(change);
    SettingsService.i.save();
  }

  @override
  Widget build(BuildContext context) {
    final MediaQueryData media = MediaQuery.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text('Reading', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              _slider(
                label: 'Font size',
                value: r.fontSize,
                min: 12,
                max: 34,
                divisions: 22,
                display: r.fontSize.round().toString(),
                onChanged: (double v) => _apply(() => r.fontSize = v),
              ),
              _slider(
                label: 'Line spacing',
                value: r.lineHeight,
                min: 1.1,
                max: 2.4,
                divisions: 26,
                display: r.lineHeight.toStringAsFixed(2),
                onChanged: (double v) => _apply(() => r.lineHeight = v),
              ),
              _slider(
                label: 'Side margin',
                value: r.marginH,
                min: 4,
                max: 48,
                divisions: 22,
                display: r.marginH.round().toString(),
                onChanged: (double v) => _apply(() => r.marginH = v),
              ),
              _slider(
                label: 'Top and bottom margin',
                value: r.marginV,
                min: 4,
                max: 48,
                divisions: 22,
                display: r.marginV.round().toString(),
                onChanged: (double v) => _apply(() => r.marginV = v),
              ),
              const SizedBox(height: 8),
              Text('Theme', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  for (final ReaderTheme t in ReaderTheme.values)
                    ChoiceChip(
                      label: Text(_themeName(t)),
                      selected: r.theme == t,
                      onSelected: (bool _) => _apply(() => r.theme = t),
                    ),
                ],
              ),
              if (r.theme == ReaderTheme.custom) ...<Widget>[
                const SizedBox(height: 12),
                Text('Background', style: Theme.of(context).textTheme.labelLarge),
                _channel('R', _red(r.customBg), (int v) => _apply(() => r.customBg = _withRed(r.customBg, v))),
                _channel('G', _green(r.customBg), (int v) => _apply(() => r.customBg = _withGreen(r.customBg, v))),
                _channel('B', _blue(r.customBg), (int v) => _apply(() => r.customBg = _withBlue(r.customBg, v))),
                const SizedBox(height: 8),
                Text('Text', style: Theme.of(context).textTheme.labelLarge),
                _channel('R', _red(r.customFg), (int v) => _apply(() => r.customFg = _withRed(r.customFg, v))),
                _channel('G', _green(r.customFg), (int v) => _apply(() => r.customFg = _withGreen(r.customFg, v))),
                _channel('B', _blue(r.customFg), (int v) => _apply(() => r.customFg = _withBlue(r.customFg, v))),
                const SizedBox(height: 8),
                Container(
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Color(r.customBg),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                  ),
                  child: Text(
                    'Preview text 预览文本',
                    style: TextStyle(color: Color(r.customFg), fontSize: 16),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Keep screen awake'),
                value: r.keepAwake,
                onChanged: (bool v) {
                  _apply(() => r.keepAwake = v);
                  Native.keepScreenOn(v);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Reopen last book on launch'),
                value: r.autoReopen,
                onChanged: (bool v) => _apply(() => r.autoReopen = v),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String display,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(label, style: Theme.of(context).textTheme.bodyMedium),
            Text(display, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _channel(String label, int value, ValueChanged<int> onChanged) {
    return Row(
      children: <Widget>[
        SizedBox(width: 18, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            min: 0,
            max: 255,
            onChanged: (double v) => onChanged(v.round()),
          ),
        ),
        SizedBox(width: 34, child: Text(value.toString(), textAlign: TextAlign.end)),
      ],
    );
  }

  String _themeName(ReaderTheme t) {
    switch (t) {
      case ReaderTheme.light:
        return 'Light';
      case ReaderTheme.dark:
        return 'Dark';
      case ReaderTheme.sepia:
        return 'Sepia';
      case ReaderTheme.custom:
        return 'Custom';
    }
  }
}

int _red(int argb) => (argb >> 16) & 0xFF;
int _green(int argb) => (argb >> 8) & 0xFF;
int _blue(int argb) => argb & 0xFF;

int _withRed(int argb, int v) => (argb & 0xFF00FFFF) | (v << 16);
int _withGreen(int argb, int v) => (argb & 0xFFFF00FF) | (v << 8);
int _withBlue(int argb, int v) => (argb & 0xFFFFFF00) | v;

/// Background and foreground for the current reader theme.
(Color, Color) readerColors(ReaderSettings r, ThemeData theme) {
  switch (r.theme) {
    case ReaderTheme.light:
      return (const Color(0xFFFDFDFB), const Color(0xFF1A1A1A));
    case ReaderTheme.dark:
      return (const Color(0xFF121212), const Color(0xFFDADADA));
    case ReaderTheme.sepia:
      return (const Color(0xFFF4ECD8), const Color(0xFF3A2F22));
    case ReaderTheme.custom:
      return (Color(r.customBg), Color(r.customFg));
  }
}

bool readerIsDark(ReaderSettings r) {
  switch (r.theme) {
    case ReaderTheme.light:
    case ReaderTheme.sepia:
      return false;
    case ReaderTheme.dark:
      return true;
    case ReaderTheme.custom:
      final int bg = r.customBg;
      final int luma = ((bg >> 16 & 0xFF) * 299 + (bg >> 8 & 0xFF) * 587 + (bg & 0xFF) * 114) ~/ 1000;
      return luma < 128;
  }
}
