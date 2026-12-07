import 'dart:convert';
import 'dart:io';

import '../core/textproc.dart';
import '../models.dart';

/// Result of one chunk translation.
class TrOut {
  TrOut({
    required this.text,
    required this.newTerms,
    required this.tokensIn,
    required this.tokensOut,
    this.truncated = false,
    this.blocked = false,
  });

  final String text;
  final List<GlossaryTerm> newTerms;
  final int tokensIn;
  final int tokensOut;

  /// True when the server stopped because it hit the token limit, so the
  /// reply is cut off mid-sentence or is a runaway.
  final bool truncated;

  /// True when the provider refused the passage, for example DeepSeek's content
  /// filter. The text is empty in that case.
  final bool blocked;
}

/// A translation failure. Fatal errors stop the job and need user action.
class TrError implements Exception {
  TrError(this.message, {this.fatal = false});

  final String message;
  final bool fatal;

  @override
  String toString() => message;
}

const String _marker = '###GLOSSARY###';

String buildSystemPrompt(List<GlossaryTerm> terms) {
  final StringBuffer b = StringBuffer();
  b.writeln('You are a professional Chinese to English literary translator working on a web novel.');
  b.writeln('Rules:');
  b.writeln('- Translate the whole passage into natural, readable English prose.');
  b.writeln('- Preserve the full meaning. Never omit, summarise, censor or soften anything.');
  b.writeln('- Keep the paragraph structure and line breaks of the source.');
  b.writeln('- Render personal names in pinyin without tone marks, family name first (王林 becomes Wang Lin).');
  b.writeln('- Keep every name, place, sect, technique and item consistent with the glossary below.');
  b.writeln('- Output only the translation. Do not add notes, headings or commentary.');
  if (terms.isNotEmpty) {
    b.writeln();
    b.writeln('Glossary (use these exact English forms):');
    for (final GlossaryTerm t in terms) {
      final String category = t.category.isEmpty ? '' : ' (${t.category})';
      final String avoid = t.badForms.isEmpty
          ? ''
          : '  [never write ${t.badForms.join(', ')}]';
      if (t.aliases.isEmpty) {
        b.writeln('${t.zh} = ${t.en}$category$avoid');
      } else {
        // Titles, nicknames and short forms all resolve to the same English
        // name so a character never picks up a second identity.
        b.writeln('${t.zh} = ${t.en}$category'
            '  [also written ${t.aliases.join(', ')} - all translate to ${t.en}]'
            '$avoid');
      }
    }
  }
  return b.toString().trim();
}

String buildUserPrompt(String chunk, String previousTail) {
  final StringBuffer b = StringBuffer();
  if (previousTail.trim().isNotEmpty) {
    b.writeln('End of your previous translation, for continuity only. Do not repeat it:');
    b.writeln('<<<');
    b.writeln(previousTail.trim());
    b.writeln('>>>');
    b.writeln();
  }
  b.writeln('Translate this passage:');
  b.writeln('<<<');
  b.writeln(chunk);
  b.writeln('>>>');
  b.writeln();
  b.writeln('After the translation, write the line $_marker on its own,');
  b.writeln('then list only proper nouns that appear in this passage and are NOT already in the glossary,');
  b.writeln('one per line, in the form 中文=English|category');
  b.writeln('where category is one of: name, place, org, realm, skill, item, other.');
  b.writeln('If there are none, write nothing after the marker.');
  return b.toString();
}

/// Splits a model reply into the translation and any new glossary terms.
(String, List<GlossaryTerm>) parseReply(String reply) {
  final RegExp re = RegExp(r'#{2,4}\s*GLOSSARY\s*#{2,4}', caseSensitive: false);
  final Match? m = re.firstMatch(reply);
  if (m == null) return (reply.trim(), <GlossaryTerm>[]);

  final String text = reply.substring(0, m.start).trim();
  final String tail = reply.substring(m.end);
  final List<GlossaryTerm> terms = <GlossaryTerm>[];
  for (final String rawLine in tail.split('\n')) {
    final String line = rawLine.trim();
    if (line.isEmpty) continue;
    final int eq = line.indexOf('=');
    if (eq <= 0) continue;
    final String zh = line.substring(0, eq).trim();
    String rest = line.substring(eq + 1).trim();
    String category = 'other';
    final int bar = rest.indexOf('|');
    if (bar >= 0) {
      category = rest.substring(bar + 1).trim().toLowerCase();
      rest = rest.substring(0, bar).trim();
    }
    if (zh.isEmpty || rest.isEmpty) continue;
    if (!RegExp(r'[\u4E00-\u9FFF]').hasMatch(zh)) continue;
    if (zh.length > 24 || rest.length > 60) continue;
    terms.add(GlossaryTerm(zh: zh, en: rest, category: category));
  }
  return (text, terms);
}

// ------------------------------------------------------------ prompt style

final RegExp _mtModelName = RegExp(
  r'(^|[/\-_ :.])(hy-?mt|hunyuan-?mt|nllb|opus-?mt|madlad|m2m)',
  caseSensitive: false,
);

/// Small translation-only models (Hunyuan-MT, NLLB and similar) were trained
/// on one fixed instruction and have no system prompt. A long chat-style
/// prompt with extra protocol is the usual cause of runaway output, so those
/// models get the plain prompt automatically.
bool usePlainPrompt(ProviderSettings s) {
  if (s.promptMode == 'plain') return true;
  if (s.promptMode == 'full') return false;
  return _mtModelName.hasMatch(s.model);
}

final RegExp _reasoningModelName = RegExp(
  r'reason|think|(^|[^a-z0-9])r1([^a-z0-9]|$)|qwq',
  caseSensitive: false,
);

/// What to ask for: 'off', 'low' or 'default' (send nothing).
String thinkingMode(ProviderSettings s) {
  if (s.thinking != 'auto') return s.thinking;
  // DeepSeek models think by default, which for translation mostly burns
  // output tokens without improving the result.
  return s.model.toLowerCase().contains('deepseek') ? 'off' : 'default';
}

/// Reasoning models spend part of the token limit thinking before they write.
bool looksLikeReasoning(String model) => _reasoningModelName.hasMatch(model);

/// The instruction Hunyuan-MT was trained on, including its terminology form.
/// The glossary is passed as reference pairs; no new terms are requested.
String buildPlainPrompt(String chunk, List<GlossaryTerm> terms) {
  final StringBuffer b = StringBuffer();
  if (terms.isNotEmpty) {
    b.writeln('参考下面的翻译：');
    int count = 0;
    for (final GlossaryTerm t in terms) {
      if (count >= 40) break;
      b.writeln('${t.zh} 翻译成 ${t.en}');
      count++;
      for (final String a in t.aliases) {
        if (count >= 40) break;
        b.writeln('$a 翻译成 ${t.en}');
        count++;
      }
    }
    b.writeln();
  }
  b.writeln('将以下文本翻译为英语，注意只需要输出翻译后的结果，不要额外解释：');
  b.writeln();
  b.write(chunk);
  return b.toString();
}

/// Upper bound on reply tokens for one chunk.
///
/// Chinese to English needs roughly one to one and a half tokens per source
/// character. Allowing double that plus headroom still stops a runaway reply
/// after a short while, instead of letting it burn the whole limit on every
/// chunk.
int cappedMaxTokens(
  int pieceChars,
  int configured, {
  required bool plain,
  bool reasoning = false,
}) {
  // A limit sized to the visible reply would cut a reasoning model off while it
  // is still thinking, leaving no text at all, so leave the limit to the user.
  if (reasoning) return configured > 0 ? configured : 16000;
  final int cap = pieceChars * 2 + (plain ? 256 : 700);
  if (configured <= 0) return cap;
  return configured < cap ? configured : cap;
}

// ----------------------------------------------------------- output checks

final RegExp _cjk = RegExp(r'[一-鿿]');

/// Returns why a reply looks wrong, or null when it looks like a translation.
String? checkOutput(String piece, String reply) {
  final String text = reply.trim();
  if (text.isEmpty) return 'came back empty';
  final int zhIn = _cjk.allMatches(piece).length;
  if (zhIn >= 150 && text.length < zhIn * 1.2) return 'was too short for the source';
  if (text.length > piece.length * 8 + 400) return 'was far longer than the source';
  if (zhIn >= 50 && _cjk.allMatches(text).length > zhIn * 0.3) {
    return 'was left in Chinese';
  }
  if (_isLooping(text)) return 'was repeating itself';
  return null;
}

/// A stuck model repeats the same phrases. Real prose almost never repeats a
/// five word run three times, so a large share of such positions is a loop.
bool _isLooping(String text) {
  final List<String> words = text.split(RegExp(r'\s+'));
  if (words.length < 60) return false;
  final List<String> keys = <String>[];
  final Map<String, int> counts = <String, int>{};
  for (int i = 0; i + 5 <= words.length; i++) {
    final String key =
        '${words[i]} ${words[i + 1]} ${words[i + 2]} ${words[i + 3]} ${words[i + 4]}';
    keys.add(key);
    counts[key] = (counts[key] ?? 0) + 1;
  }
  int repeated = 0;
  for (final String k in keys) {
    if ((counts[k] ?? 0) >= 3) repeated++;
  }
  return repeated >= keys.length * 0.15;
}

/// Drops sentences that merely repeat one of the last few. Used only as a
/// last resort on text that is being kept anyway.
String collapseRepeats(String text) {
  final RegExp sentence = RegExp(r'[^.!?\n]+[.!?"”’)]*\s*|\n+');
  final List<String> kept = <String>[];
  for (final Match m in sentence.allMatches(text)) {
    final String s = m.group(0)!;
    final String key = s.trim();
    if (key.length >= 20) {
      final int from = kept.length > 6 ? kept.length - 6 : 0;
      bool dup = false;
      for (int i = from; i < kept.length; i++) {
        if (kept[i].trim() == key) {
          dup = true;
          break;
        }
      }
      if (dup) continue;
    }
    kept.add(s);
  }
  return kept.join().trim();
}

// ------------------------------------------------------------------- http

/// One client for the whole app.
///
/// A translation job fires hundreds of requests at the same host, so reusing
/// the client keeps the TCP and TLS session alive between chunks instead of
/// paying for a fresh handshake every time.
HttpClient? _sharedClient;

HttpClient _client() {
  final HttpClient existing = _sharedClient ?? HttpClient();
  if (_sharedClient == null) {
    existing.idleTimeout = const Duration(seconds: 60);
    existing.autoUncompress = true;
    _sharedClient = existing;
  }
  return existing;
}

Future<Map<String, dynamic>> _httpJson({
  required String method,
  required String url,
  required Map<String, String> headers,
  Map<String, dynamic>? body,
  required int timeoutSeconds,
}) async {
  final int seconds = timeoutSeconds < 15 ? 15 : timeoutSeconds;
  final HttpClient client = _client();
  client.connectionTimeout = Duration(seconds: seconds);
  try {
    final Uri uri = Uri.parse(url);
    final HttpClientRequest request = method == 'GET'
        ? await client.getUrl(uri)
        : await client.postUrl(uri);
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
    headers.forEach(request.headers.set);
    if (body != null) {
      final List<int> payload = utf8.encode(jsonEncode(body));
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      request.headers.set(HttpHeaders.contentLengthHeader, payload.length.toString());
      request.add(payload);
    }
    final HttpClientResponse response =
        await request.close().timeout(Duration(seconds: seconds));
    final String text = await response.transform(utf8.decoder).join();
    final int code = response.statusCode;

    if (code < 200 || code >= 300) {
      final String detail = _errorDetail(text);
      final bool fatal = code == 400 || code == 401 || code == 403 || code == 404 || code == 422;
      throw TrError('HTTP $code: $detail', fatal: fatal);
    }
    if (text.trim().isEmpty) {
      throw TrError('The server returned an empty response.');
    }
    final Object? decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return decoded.cast<String, dynamic>();
    throw TrError('Unexpected response format from the server.');
  } on TrError {
    rethrow;
  } on SocketException catch (e) {
    throw TrError('Network error: ${e.message}');
  } on HttpException catch (e) {
    throw TrError('Network error: ${e.message}');
  } on FormatException {
    throw TrError('The server sent a reply that was not valid JSON.');
  } catch (e) {
    throw TrError('Request failed: $e');
  }
}

String _errorDetail(String body) {
  if (body.trim().isEmpty) return 'no details';
  try {
    final Object? decoded = jsonDecode(body);
    if (decoded is Map) {
      final Object? error = decoded['error'];
      if (error is Map && error['message'] is String) return error['message'] as String;
      if (error is String) return error;
      if (decoded['message'] is String) return decoded['message'] as String;
    }
  } catch (_) {
    // Fall through to the raw text.
  }
  final String flat = body.replaceAll(RegExp(r'\s+'), ' ').trim();
  return flat.length > 180 ? '${flat.substring(0, 180)}…' : flat;
}

// -------------------------------------------------------------- providers

abstract class Translator {
  Translator(this.settings);

  final ProviderSettings settings;

  bool get supportsGlossary;

  Future<TrOut> translate({
    required String chunk,
    required String previousTail,
    required List<GlossaryTerm> glossary,
  });

  /// Returns null when the connection works, otherwise a message.
  Future<String?> test();

  static Translator create(TrProviderKind kind, ProviderSettings settings) {
    switch (kind) {
      case TrProviderKind.openai:
        return OpenAiTranslator(settings);
      case TrProviderKind.anthropic:
        return AnthropicTranslator(settings);
      case TrProviderKind.google:
        return GoogleTranslator(settings);
    }
  }
}

class OpenAiTranslator extends Translator {
  OpenAiTranslator(super.settings);

  /// Set once a server refuses the extra sampling fields, so later chunks do
  /// not pay for a failed request first.
  bool _extrasRejected = false;

  /// Set once a reply carries reasoning text. Some models think by default
  /// even though their name gives no hint (DeepSeek's deepseek-flash, for
  /// one), and a reply limit sized for the visible text would cut them off
  /// while still thinking. Learned from the first reply, not guessed.
  bool _seenReasoning = false;

  /// Set once the server refuses the thinking fields, so they stop being sent.
  bool _thinkingRejected = false;

  @override
  bool get supportsGlossary => true;

  String get _chatUrl {
    String base = settings.baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.contains('/chat/completions')) return base;
    if (base.endsWith('/v1')) return '$base/chat/completions';
    return '$base/v1/chat/completions';
  }

  String get _modelsUrl {
    String base = settings.baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    base = base.replaceAll('/chat/completions', '');
    if (base.endsWith('/v1')) return '$base/models';
    return '$base/v1/models';
  }

  Map<String, String> get _headers => <String, String>{
        'Authorization': 'Bearer ${settings.apiKey.trim()}',
        'Accept': 'application/json',
      };

  Future<Map<String, dynamic>> _post(Map<String, dynamic> body) => _httpJson(
        method: 'POST',
        url: _chatUrl,
        headers: _headers,
        body: body,
        timeoutSeconds: settings.timeoutSeconds,
      );

  @override
  Future<TrOut> translate({
    required String chunk,
    required String previousTail,
    required List<GlossaryTerm> glossary,
  }) async {
    final bool plain = usePlainPrompt(settings);
    final String thinking = _thinkingRejected ? 'default' : thinkingMode(settings);
    final bool reasoning = _seenReasoning ||
        (thinking != 'off' && looksLikeReasoning(settings.model));

    // Plain mode sends one user message and nothing else: these models have
    // no system prompt and ignore the previous-translation context.
    final List<Map<String, String>> messages = plain
        ? <Map<String, String>>[
            <String, String>{'role': 'user', 'content': buildPlainPrompt(chunk, glossary)},
          ]
        : <Map<String, String>>[
            <String, String>{'role': 'system', 'content': buildSystemPrompt(glossary)},
            <String, String>{'role': 'user', 'content': buildUserPrompt(chunk, previousTail)},
          ];

    final Map<String, dynamic> body = <String, dynamic>{
      'model': settings.model.trim(),
      // Hunyuan-MT's published sampling. A low temperature on a small model
      // makes it far more likely to fall into a repetition loop.
      'temperature': plain ? 0.7 : settings.temperature,
      'max_tokens': cappedMaxTokens(
        chunk.length,
        settings.maxTokens,
        plain: plain,
        reasoning: reasoning,
      ),
      'messages': messages,
    };
    if (thinking == 'off') {
      body['thinking'] = <String, String>{'type': 'disabled'};
    } else if (thinking == 'low') {
      body['thinking'] = <String, String>{'type': 'enabled'};
      body['reasoning_effort'] = 'low';
    }
    if (plain) {
      body['top_p'] = 0.6;
      if (!_extrasRejected) {
        body['top_k'] = 20;
        body['repetition_penalty'] = 1.05;
      }
    }

    Map<String, dynamic> json;
    try {
      json = await _post(body);
    } on TrError catch (e) {
      // Servers may reject fields they do not know: the extra sampling fields
      // for small models, or DeepSeek's thinking switch on other providers.
      // Drop them once, remember that, and retry.
      final bool sentSampling = body.containsKey('top_k');
      final bool sentThinking =
          body.containsKey('thinking') || body.containsKey('reasoning_effort');
      if (e.message.startsWith('HTTP 400') && (sentSampling || sentThinking)) {
        if (sentSampling) {
          _extrasRejected = true;
          body.remove('top_k');
          body.remove('repetition_penalty');
        }
        if (sentThinking) {
          _thinkingRejected = true;
          body.remove('thinking');
          body.remove('reasoning_effort');
        }
        json = await _post(body);
      } else {
        rethrow;
      }
    }

    final Object? choices = json['choices'];
    if (choices is! List || choices.isEmpty) {
      throw TrError('The server returned no translation.', fatal: true);
    }
    final Object? first = choices.first;
    if (first is! Map) throw TrError('Unexpected response shape.', fatal: true);
    final Object? finish = first['finish_reason'];
    final Object? message = first['message'];
    String content = '';
    bool hadReasoning = false;
    if (message is Map) {
      if (message['content'] is String) content = message['content'] as String;
      final Object? thought = message['reasoning_content'] ?? message['reasoning'];
      hadReasoning = thought is String && thought.trim().isNotEmpty;
    }
    if (hadReasoning) _seenReasoning = true;

    int tokensIn = 0;
    int tokensOut = 0;
    final Object? usage = json['usage'];
    if (usage is Map) {
      tokensIn = (usage['prompt_tokens'] as num?)?.toInt() ?? 0;
      tokensOut = (usage['completion_tokens'] as num?)?.toInt() ?? 0;
    }

    if (content.trim().isEmpty) {
      // Providers have different reasons for an empty reply and each needs a
      // different response, so work out which one this was.
      if (finish == 'content_filter') {
        return TrOut(
          text: '',
          newTerms: <GlossaryTerm>[],
          tokensIn: tokensIn,
          tokensOut: tokensOut,
          blocked: true,
        );
      }
      if (finish == 'length') {
        // A capped request that ran out while thinking: now that the model is
        // known to reason, retry once with the full Max Tokens. The retry
        // cannot loop, because the reasoning flag is set for it.
        if (hadReasoning && !reasoning) {
          return translate(
            chunk: chunk,
            previousTail: previousTail,
            glossary: glossary,
          );
        }
        throw TrError(
          hadReasoning
              ? 'The model used its whole token limit thinking and wrote no '
                  'translation. Set Thinking to Off in Settings, or raise Max '
                  'Tokens (8000 or more for reasoning models).'
              : 'The reply hit the token limit before any text appeared. Raise '
                  'Max Tokens or lower Characters per chunk.',
          fatal: true,
        );
      }
      if (finish == 'insufficient_system_resource') {
        throw TrError('The server was out of resources and dropped the request.');
      }
      throw TrError('The server returned an empty translation '
          '(finish reason: ${finish ?? 'none'}${hadReasoning ? ', reasoning only' : ''}).');
    }

    final (String, List<GlossaryTerm>) parsed =
        plain ? (content.trim(), <GlossaryTerm>[]) : parseReply(content);
    return TrOut(
      text: parsed.$1,
      newTerms: parsed.$2,
      tokensIn: tokensIn,
      tokensOut: tokensOut,
      truncated: finish == 'length',
    );
  }

  @override
  Future<String?> test() async {
    if (settings.baseUrl.trim().isEmpty) return 'Set the API URL first.';
    try {
      await _httpJson(
        method: 'GET',
        url: _modelsUrl,
        headers: _headers,
        timeoutSeconds: settings.timeoutSeconds,
      );
      return null;
    } catch (_) {
      // Some servers do not expose /models; try a very small completion.
      try {
        await _post(<String, dynamic>{
          'model': settings.model.trim(),
          'max_tokens': 5,
          'messages': <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'ping'},
          ],
        });
        return null;
      } on TrError catch (e) {
        return e.message;
      } catch (e) {
        return e.toString();
      }
    }
  }
}

class AnthropicTranslator extends Translator {
  AnthropicTranslator(super.settings);

  @override
  bool get supportsGlossary => true;

  String get _url {
    String base = settings.baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.endsWith('/v1/messages')) return base;
    return '$base/v1/messages';
  }

  Map<String, String> get _headers => <String, String>{
        'x-api-key': settings.apiKey.trim(),
        'anthropic-version': '2023-06-01',
        'Accept': 'application/json',
      };

  @override
  Future<TrOut> translate({
    required String chunk,
    required String previousTail,
    required List<GlossaryTerm> glossary,
  }) async {
    final bool plain = usePlainPrompt(settings);
    final Map<String, dynamic> body = <String, dynamic>{
      'model': settings.model.trim(),
      'max_tokens': cappedMaxTokens(chunk.length, settings.maxTokens, plain: plain),
      'temperature': plain ? 0.7 : settings.temperature,
      'messages': <Map<String, String>>[
        <String, String>{
          'role': 'user',
          'content': plain
              ? buildPlainPrompt(chunk, glossary)
              : buildUserPrompt(chunk, previousTail),
        },
      ],
    };
    if (!plain) body['system'] = buildSystemPrompt(glossary);

    final Map<String, dynamic> json = await _httpJson(
      method: 'POST',
      url: _url,
      headers: _headers,
      body: body,
      timeoutSeconds: settings.timeoutSeconds,
    );

    final Object? content = json['content'];
    if (content is! List || content.isEmpty) {
      throw TrError('The server returned no translation.', fatal: true);
    }
    final StringBuffer buffer = StringBuffer();
    for (final Object? block in content) {
      if (block is Map && block['type'] == 'text' && block['text'] is String) {
        buffer.write(block['text'] as String);
      }
    }
    final String text = buffer.toString();
    if (text.trim().isEmpty) {
      throw TrError('The server returned an empty translation.');
    }

    int tokensIn = 0;
    int tokensOut = 0;
    final Object? usage = json['usage'];
    if (usage is Map) {
      tokensIn = (usage['input_tokens'] as num?)?.toInt() ?? 0;
      tokensOut = (usage['output_tokens'] as num?)?.toInt() ?? 0;
    }
    final (String, List<GlossaryTerm>) parsed =
        plain ? (text.trim(), <GlossaryTerm>[]) : parseReply(text);
    return TrOut(
      text: parsed.$1,
      newTerms: parsed.$2,
      tokensIn: tokensIn,
      tokensOut: tokensOut,
      truncated: json['stop_reason'] == 'max_tokens',
    );
  }

  @override
  Future<String?> test() async {
    if (settings.baseUrl.trim().isEmpty) return 'Set the API URL first.';
    try {
      await _httpJson(
        method: 'POST',
        url: _url,
        headers: _headers,
        body: <String, dynamic>{
          'model': settings.model.trim(),
          'max_tokens': 8,
          'messages': <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'ping'},
          ],
        },
        timeoutSeconds: settings.timeoutSeconds,
      );
      return null;
    } on TrError catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }
}

class GoogleTranslator extends Translator {
  GoogleTranslator(super.settings);

  @override
  bool get supportsGlossary => false;

  String get _url {
    String base = settings.baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.isEmpty) base = 'https://translation.googleapis.com';
    return '$base/language/translate/v2?key=${Uri.encodeQueryComponent(settings.apiKey.trim())}';
  }

  Future<String> _call(String text) async {
    final Map<String, dynamic> json = await _httpJson(
      method: 'POST',
      url: _url,
      headers: <String, String>{'Accept': 'application/json'},
      body: <String, dynamic>{
        'q': text,
        'source': 'zh-CN',
        'target': 'en',
        'format': 'text',
      },
      timeoutSeconds: settings.timeoutSeconds,
    );
    final Object? data = json['data'];
    if (data is! Map) throw TrError('Unexpected response from Google Translate.', fatal: true);
    final Object? translations = data['translations'];
    if (translations is! List || translations.isEmpty) {
      throw TrError('Google Translate returned no text.');
    }
    final Object? first = translations.first;
    if (first is! Map || first['translatedText'] is! String) {
      throw TrError('Google Translate returned no text.');
    }
    return decodeEntities(first['translatedText'] as String);
  }

  @override
  Future<TrOut> translate({
    required String chunk,
    required String previousTail,
    required List<GlossaryTerm> glossary,
  }) async {
    final String text = await _call(chunk);
    return TrOut(text: text, newTerms: <GlossaryTerm>[], tokensIn: 0, tokensOut: 0);
  }

  @override
  Future<String?> test() async {
    if (settings.apiKey.trim().isEmpty) return 'Set the API key first.';
    try {
      await _call('你好');
      return null;
    } on TrError catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }
}
