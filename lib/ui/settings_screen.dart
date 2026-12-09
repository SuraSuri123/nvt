import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/native.dart';
import '../models.dart';
import '../services/settings.dart';
import '../services/translate.dart';
import 'common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final SettingsService _svc = SettingsService.i;

  late TextEditingController _url;
  late TextEditingController _key;
  late TextEditingController _model;
  late TextEditingController _timeout;
  late TextEditingController _temperature;
  late TextEditingController _maxTokens;
  late TextEditingController _chunk;
  late TextEditingController _context;
  late TextEditingController _lanes;

  bool _testing = false;
  String _testResult = '';
  bool _testOk = false;
  bool _showKey = false;
  late String _promptMode;
  late String _thinking;

  AppSettings get s => _svc.s;

  @override
  void initState() {
    super.initState();
    final ProviderSettings p = s.active;
    _url = TextEditingController(text: p.baseUrl);
    _key = TextEditingController(text: p.apiKey);
    _model = TextEditingController(text: p.model);
    _timeout = TextEditingController(text: p.timeoutSeconds.toString());
    _temperature = TextEditingController(text: p.temperature.toString());
    _maxTokens = TextEditingController(text: p.maxTokens.toString());
    _promptMode = p.promptMode;
    _thinking = p.thinking;
    _chunk = TextEditingController(text: s.chunkChars.toString());
    _context = TextEditingController(text: s.contextChars.toString());
    _lanes = TextEditingController(text: s.concurrency.toString());
  }

  @override
  void dispose() {
    _commit();
    _url.dispose();
    _key.dispose();
    _model.dispose();
    _timeout.dispose();
    _temperature.dispose();
    _maxTokens.dispose();
    _chunk.dispose();
    _context.dispose();
    _lanes.dispose();
    super.dispose();
  }

  void _commit() {
    final ProviderSettings p = s.active;
    p.baseUrl = _url.text.trim();
    p.apiKey = _key.text.trim();
    p.model = _model.text.trim();
    p.timeoutSeconds = int.tryParse(_timeout.text.trim()) ?? p.timeoutSeconds;
    p.temperature = double.tryParse(_temperature.text.trim()) ?? p.temperature;
    p.maxTokens = int.tryParse(_maxTokens.text.trim()) ?? p.maxTokens;
    p.promptMode = _promptMode;
    p.thinking = _thinking;

    int chunk = int.tryParse(_chunk.text.trim()) ?? s.chunkChars;
    if (chunk < 400) chunk = 400;
    if (chunk > 12000) chunk = 12000;
    s.chunkChars = chunk;

    int lanes = int.tryParse(_lanes.text.trim()) ?? s.concurrency;
    if (lanes < 1) lanes = 1;
    if (lanes > 8) lanes = 8;
    s.concurrency = lanes;

    int context = int.tryParse(_context.text.trim()) ?? s.contextChars;
    if (context < 0) context = 0;
    if (context > 4000) context = 4000;
    s.contextChars = context;

    _svc.save();
  }

  void _switchProvider(TrProviderKind kind) {
    _commit();
    setState(() {
      s.provider = kind;
      final ProviderSettings p = s.active;
      _url.text = p.baseUrl;
      _key.text = p.apiKey;
      _model.text = p.model;
      _timeout.text = p.timeoutSeconds.toString();
      _temperature.text = p.temperature.toString();
      _maxTokens.text = p.maxTokens.toString();
      _promptMode = p.promptMode;
      _thinking = p.thinking;
      _testResult = '';
      _testOk = false;
    });
    _svc.save();
  }

  Future<void> _test() async {
    _commit();
    setState(() {
      _testing = true;
      _testResult = '';
    });
    final Translator translator = Translator.create(s.provider, s.active);
    String? error;
    try {
      error = await translator.test();
    } catch (e) {
      error = e.toString();
    }
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testOk = error == null;
      _testResult = error == null ? 'OK' : 'Connection Failed — $error';
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool isGoogle = s.provider == TrProviderKind.google;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: <Widget>[
          const SectionHeader('Translation provider'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: DropdownButtonFormField<TrProviderKind>(
              value: s.provider,
              decoration: const InputDecoration(
                labelText: 'Provider',
                border: OutlineInputBorder(),
              ),
              items: TrProviderKind.values
                  .map((TrProviderKind k) => DropdownMenuItem<TrProviderKind>(
                        value: k,
                        child: Text(providerLabel(k)),
                      ))
                  .toList(),
              onChanged: (TrProviderKind? v) {
                if (v != null) _switchProvider(v);
              },
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _url,
            builder: (BuildContext ctx, TextEditingValue value, Widget? _) => _field(
              controller: _url,
              label: 'API URL',
              hint: _urlHint(),
              keyboard: TextInputType.url,
              warning: _cleartextWarning(value.text),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _key,
              obscureText: !_showKey,
              decoration: InputDecoration(
                labelText: 'API key',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _showKey = !_showKey),
                ),
              ),
            ),
          ),
          if (!isGoogle)
            _field(
              controller: _model,
              label: 'Model',
              hint: s.provider == TrProviderKind.anthropic
                  ? 'claude-sonnet-4-5'
                  : 'gpt-4o-mini',
            ),
          if (!isGoogle)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: DropdownButtonFormField<String>(
                value: _promptMode,
                decoration: InputDecoration(
                  labelText: 'Prompt style',
                  border: const OutlineInputBorder(),
                  helperText: _promptHelp(),
                  helperMaxLines: 6,
                ),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem<String>(value: 'auto', child: Text('Auto')),
                  DropdownMenuItem<String>(value: 'full', child: Text('Full')),
                  DropdownMenuItem<String>(value: 'plain', child: Text('Plain')),
                ],
                onChanged: (String? v) {
                  if (v != null) setState(() => _promptMode = v);
                },
              ),
            ),
          if (s.provider == TrProviderKind.openai)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: DropdownButtonFormField<String>(
                value: _thinking,
                decoration: InputDecoration(
                  labelText: 'Thinking',
                  border: const OutlineInputBorder(),
                  helperText: _thinkingHelp(),
                  helperMaxLines: 5,
                ),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem<String>(value: 'auto', child: Text('Auto')),
                  DropdownMenuItem<String>(value: 'off', child: Text('Off')),
                  DropdownMenuItem<String>(value: 'low', child: Text('Low')),
                  DropdownMenuItem<String>(value: 'default', child: Text('Model default')),
                ],
                onChanged: (String? v) {
                  if (v != null) setState(() => _thinking = v);
                },
              ),
            ),
          Row(
            children: <Widget>[
              Expanded(
                child: _field(
                  controller: _timeout,
                  label: 'Timeout (s)',
                  keyboard: TextInputType.number,
                  digitsOnly: true,
                ),
              ),
              if (!isGoogle)
                Expanded(
                  child: _field(
                    controller: _temperature,
                    label: 'Temperature',
                    keyboard: const TextInputType.numberWithOptions(decimal: true),
                  ),
                ),
            ],
          ),
          if (!isGoogle)
            _field(
              controller: _maxTokens,
              label: 'Max tokens per reply',
              keyboard: TextInputType.number,
              digitsOnly: true,
              helper: 'Must be large enough for a whole chunk, or the reply gets cut off.',
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              children: <Widget>[
                FilledButton.tonalIcon(
                  onPressed: _testing ? null : _test,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering),
                  label: const Text('Test connection'),
                ),
                const SizedBox(width: 12),
                if (_testResult.isNotEmpty)
                  Expanded(
                    child: Text(
                      _testResult,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _testOk ? Colors.green.shade700 : theme.colorScheme.error,
                        fontWeight: _testOk ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (isGoogle)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Google Translate works sentence by sentence. It is fast and cheap but it '
                'cannot use the glossary or previous context, so names may vary.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),

          const SectionHeader('Chunking'),
          _field(
            controller: _chunk,
            label: 'Characters per chunk',
            keyboard: TextInputType.number,
            digitsOnly: true,
            helper: 'Smaller chunks are safer on slow connections. 1500 to 3000 works well.',
          ),
          _field(
            controller: _lanes,
            label: 'Chapters at once',
            keyboard: TextInputType.number,
            digitsOnly: true,
            helper: 'How many chapters translate in parallel, 1 to 8. '
                'Three is a good start. Chunks inside a chapter still run in '
                'order, so continuity is unaffected. Raise it only if your '
                'provider does not rate limit you.',
          ),
          _field(
            controller: _context,
            label: 'Context characters',
            keyboard: TextInputType.number,
            digitsOnly: true,
            helper: 'Tail of the previous translation sent for continuity. 0 disables it.',
          ),

          const SectionHeader('Reading'),
          SwitchListTile(
            title: const Text('Keep screen awake while reading'),
            value: s.reader.keepAwake,
            onChanged: (bool v) {
              setState(() => s.reader.keepAwake = v);
              Native.keepScreenOn(v);
              _svc.save();
            },
          ),
          SwitchListTile(
            title: const Text('Reopen last book on launch'),
            value: s.reader.autoReopen,
            onChanged: (bool v) {
              setState(() => s.reader.autoReopen = v);
              _svc.save();
            },
          ),

          const SectionHeader('About'),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 0),
            child: Text(
              'NVT 1.0.0\n\n'
              'Everything stays on this device. There is no account, no analytics and no '
              'cloud sync. Books are stored in the app private folder and exports are '
              'written to Download/NVT.',
            ),
          ),
        ],
      ),
    );
  }

  String _thinkingHelp() {
    final ProviderSettings probe = ProviderSettings.defaults(s.provider)
      ..model = _model.text.trim()
      ..thinking = _thinking;
    final String mode = thinkingMode(probe);
    final String now = _thinking == 'auto'
        ? 'Auto is using ${mode == 'off' ? 'Off' : 'the model default'} for this model. '
        : '';
    return '${now}Reasoning models such as deepseek-flash think before they '
        'answer, which is billed as output and rarely helps translation. Off is '
        'cheapest and fastest. Servers that do not know the switch ignore it.';
  }

  String _promptHelp() {
    final ProviderSettings probe = ProviderSettings.defaults(s.provider)
      ..model = _model.text.trim()
      ..promptMode = _promptMode;
    final bool plain = usePlainPrompt(probe);
    final String mode = _promptMode == 'auto'
        ? (plain ? 'Auto is using Plain for this model.' : 'Auto is using Full for this model.')
        : '';
    final String detail = plain
        ? 'Plain sends only the short instruction that small translation models '
            '(Hunyuan-MT, NLLB) were trained on, with sampling from the model card. '
            'The glossary is passed as reference pairs; new names are not collected '
            'and previous-chapter context is not sent.'
        : 'Full sends the long translator prompt with glossary, context and new-term '
            'collection. Use it for general chat models.';
    return mode.isEmpty ? detail : '$mode $detail';
  }

  String? _cleartextWarning(String text) {
    final Uri? uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme.toLowerCase() != 'http') return null;
    if (_isLocalHost(uri.host.toLowerCase())) return null;
    return 'Not encrypted. Your API key and the book text are sent in plain '
        'text and can be read on the network. Use https:// unless this server '
        'is on your own network.';
  }

  static bool _isLocalHost(String host) {
    if (host.isEmpty) return false;
    if (host.contains(':')) {
      return host == '::1' ||
          host.startsWith('fc') ||
          host.startsWith('fd') ||
          host.startsWith('fe8') ||
          host.startsWith('fe9') ||
          host.startsWith('fea') ||
          host.startsWith('feb');
    }
    final List<String> parts = host.split('.');
    final RegExp octet = RegExp(r'^(0|[1-9][0-9]{0,2})$');
    if (parts.length == 4 && parts.every(octet.hasMatch)) {
      final List<int> o = parts.map(int.parse).toList();
      if (o.any((int v) => v > 255)) return false;
      return o[0] == 127 ||
          o[0] == 10 ||
          (o[0] == 192 && o[1] == 168) ||
          (o[0] == 172 && o[1] >= 16 && o[1] <= 31) ||
          (o[0] == 169 && o[1] == 254) ||
          (o[0] == 100 && o[1] >= 64 && o[1] <= 127);
    }
    final RegExp numeric = RegExp(r'^(0x[0-9a-f]*|[0-9]+)$');
    if (parts.every(numeric.hasMatch)) return false;
    return !host.contains('.') ||
        host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.lan') ||
        host.endsWith('.home.arpa') ||
        host.endsWith('.internal');
  }

  String _urlHint() {
    switch (s.provider) {
      case TrProviderKind.openai:
        return 'https://api.openai.com/v1  ·  http://192.168.1.20:1234/v1';
      case TrProviderKind.anthropic:
        return 'https://api.anthropic.com';
      case TrProviderKind.google:
        return 'https://translation.googleapis.com';
    }
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    String? hint,
    String? helper,
    String? warning,
    TextInputType keyboard = TextInputType.text,
    bool digitsOnly = false,
  }) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: TextField(
        controller: controller,
        keyboardType: keyboard,
        inputFormatters: digitsOnly
            ? <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly]
            : null,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: warning ?? helper,
          helperMaxLines: 3,
          helperStyle: warning == null
              ? null
              : theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}
