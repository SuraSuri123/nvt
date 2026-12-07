import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void snack(BuildContext context, String message) {
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  String okLabel = 'OK',
  bool destructive = false,
}) async {
  final bool? out = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) {
      return AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: destructive
                ? TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error)
                : null,
            child: Text(okLabel),
          ),
        ],
      );
    },
  );
  return out ?? false;
}

class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            letterSpacing: 0.6,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(value, style: theme.textTheme.titleSmall),
      ],
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
      child: Text(
        text.toUpperCase(),
        style: theme.textTheme.labelSmall?.copyWith(
          letterSpacing: 0.8,
          fontWeight: FontWeight.w600,
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 56, color: theme.colorScheme.outline),
            const SizedBox(height: 16),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A one-field text prompt.
///
/// The dialog owns its controller and disposes it from its own [State], so the
/// controller can never be torn down while the dialog is still on screen.
/// Disposing a controller straight after `await showDialog(...)` looks correct
/// but fires while the route is still animating out, which crashes the field.
///
/// Returns null when the user cancels, otherwise the trimmed text.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String label = '',
  String? helper,
  String initial = '',
  String okLabel = 'Save',
  bool digitsOnly = false,
}) {
  return showDialog<String>(
    context: context,
    builder: (BuildContext ctx) => _TextPrompt(
      title: title,
      label: label,
      helper: helper,
      initial: initial,
      okLabel: okLabel,
      digitsOnly: digitsOnly,
    ),
  );
}

class _TextPrompt extends StatefulWidget {
  const _TextPrompt({
    required this.title,
    required this.label,
    required this.helper,
    required this.initial,
    required this.okLabel,
    required this.digitsOnly,
  });

  final String title;
  final String label;
  final String? helper;
  final String initial;
  final String okLabel;
  final bool digitsOnly;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: widget.digitsOnly ? TextInputType.number : TextInputType.text,
        inputFormatters: widget.digitsOnly
            ? <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly]
            : null,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: widget.label.isEmpty ? null : widget.label,
          helperText: widget.helper,
          helperMaxLines: 2,
          border: const OutlineInputBorder(),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: Text(widget.okLabel)),
      ],
    );
  }
}

/// Runs a long task behind a modal progress dialog.
///
/// The status notifier is deliberately not disposed: the dialog element is its
/// only listener and dies with the route, so disposing here would race the
/// exit animation the same way a dialog-owned controller would.
Future<T> runWithProgress<T>(
  BuildContext context,
  String title,
  Future<T> Function(void Function(String)) task,
) async {
  final ValueNotifier<String> status = ValueNotifier<String>('Working…');
  final NavigatorState navigator = Navigator.of(context);

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text(title),
      content: Row(
        children: <Widget>[
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: status,
              builder: (BuildContext ctx, String value, Widget? _) => Text(value),
            ),
          ),
        ],
      ),
    ),
  );

  try {
    return await task((String s) => status.value = s);
  } finally {
    if (navigator.canPop()) navigator.pop();
  }
}

/// Two-field dialog for a book's title and author.
///
/// Like the other dialogs here it owns its controllers and disposes them from
/// its own State, so they cannot be torn down while the route animates out.
/// Returns (title, author), or null when cancelled.
Future<(String, String)?> promptTitleAuthor(
  BuildContext context, {
  required String title,
  required String author,
}) {
  return showDialog<(String, String)>(
    context: context,
    builder: (BuildContext ctx) => _TitleAuthorDialog(title: title, author: author),
  );
}

class _TitleAuthorDialog extends StatefulWidget {
  const _TitleAuthorDialog({required this.title, required this.author});

  final String title;
  final String author;

  @override
  State<_TitleAuthorDialog> createState() => _TitleAuthorDialogState();
}

class _TitleAuthorDialogState extends State<_TitleAuthorDialog> {
  late final TextEditingController _title;
  late final TextEditingController _author;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.title);
    _author = TextEditingController(text: widget.author);
  }

  @override
  void dispose() {
    _title.dispose();
    _author.dispose();
    super.dispose();
  }

  void _submit() {
    final String title = _title.text.trim();
    if (title.isEmpty) return;
    Navigator.of(context).pop((title, _author.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Rename book'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            controller: _title,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Title',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _author,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              labelText: 'Author (optional)',
              border: OutlineInputBorder(),
            ),
          ),
        ],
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
