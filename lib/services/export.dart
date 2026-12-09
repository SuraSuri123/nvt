import '../core/native.dart';
import '../core/util.dart';
import '../models.dart';
import 'tr_manager.dart';

class ExportService {
  ExportService._();

  static Future<JobState?> _stateFor(BookMeta meta) async {
    final TranslationManager manager = TranslationManager.instance;
    if (manager.bookId == meta.id) return manager.state;
    final Map<String, dynamic>? raw = await jsonRead(AppDirs.trStateFile(meta.id));
    if (raw == null) return null;
    return JobState.fromJson(raw, 2000);
  }

  static Future<String> _buildBody(BookMeta meta, JobState state) async {
    final StringBuffer out = StringBuffer();

    for (int chapter = 0; chapter < meta.chapterCount; chapter++) {
      final ChapterPlan? plan = state.chapters[chapter];
      if (plan == null) continue;
      for (int chunk = 0; chunk < plan.chunkCount; chunk++) {
        if (!plan.done[chunk]) continue;
        final String text = await readTextFile(AppDirs.chunkFile(meta.id, chapter, chunk));
        if (text.trim().isEmpty) continue;
        out.write(text.trim());
        out.write('\n\n');
      }
    }
    return out.toString().trimRight();
  }

  static Future<String> exportTranslation(BookMeta meta, {required bool partial}) async {
    final JobState? state = await _stateFor(meta);
    if (state == null) {
      throw Exception('Nothing has been translated yet.');
    }
    final String body = await _buildBody(meta, state);
    if (body.trim().isEmpty) {
      throw Exception('Nothing has been translated yet.');
    }

    final List<int> scope = state.targets(meta.chapterCount);
    int total = 0;
    for (final int c in scope) {
      if (c < meta.chapterLens.length) total += meta.chapterLens[c];
    }
    final double fraction = total <= 0
        ? 0
        : (state.doneCharsIn(scope) / total).clamp(0.0, 1.0).toDouble();
    final int percent = (fraction * 100).round();
    final bool partOnly = state.selection.isNotEmpty;

    final StringBuffer out = StringBuffer();
    out.writeln(meta.title);
    if (meta.author.isNotEmpty) out.writeln('by ${meta.author}');
    out.writeln(partOnly
        ? 'English translation · ${scope.length} selected chapters · '
            '$percent% complete · ${todayString()}'
        : 'English translation · $percent% complete · ${todayString()}');
    out.writeln();
    out.writeln('---');
    out.writeln();
    out.write(body);
    if (partial && percent < 100) {
      out.writeln();
      out.writeln();
      out.writeln('[--- translation paused here ---]');
    }

    final String name = partOnly
        ? '${sanitizeFileName(meta.title)}_EN_part_${percent}pct_${stamp()}.txt'
        : '${sanitizeFileName(meta.title)}_EN_${percent}pct_${stamp()}.txt';
    return Native.saveDownload(name, out.toString());
  }
}
