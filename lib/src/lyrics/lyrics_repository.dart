import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db_path.dart';
import '../core/json_parse.dart';
import '../player/player_provider.dart';
import '../plugin/fallback_modules/registry.dart';
import '../plugin/fallback_modules/types.dart';
import '../plugin/plugin_engine.dart';
import '../plugin/plugin_provider.dart';
import '../plugin/plugin_search.dart';
import '../rust/api.dart' as frb;
import 'lyric_model.dart';

final Map<String, List<LyricLine>> _linesCache = {};
const int _lyricsCacheMax = 8;

void _cacheLyrics(String key, List<LyricLine> lines) {
  if (key.isEmpty || lines.isEmpty) return;
  _linesCache[key] = lines;
  if (_linesCache.length > _lyricsCacheMax) {
    _linesCache.remove(_linesCache.keys.first);
  }
}

/// 歌词仓库：按来源获取/解析/缓存歌词。
class LyricsRepository {
  LyricsRepository(this._ref);

  final Ref _ref;

  Future<List<LyricLine>> fetchLyrics(QueueItem item) async {
    final key = _keyOf(item);
    final cached = _linesCache[key];
    if (cached != null) return cached;
    try {
      final payload = await fetchPayloadJson(item);
      if (payload.isEmpty || payload == 'null') return const [];
      final lines = parsePayload(payload);
      if (lines.isNotEmpty) _cacheLyrics(key, lines);
      return lines;
    } catch (_) {
      return const [];
    }
  }

  Future<String> fetchPayloadJson(QueueItem item) async {
    final onlineSongJson = item.onlineSongJson;
    if (onlineSongJson != null && onlineSongJson.isNotEmpty) {
      final pluginText = await _fetchPluginLyric(item);
      if (pluginText.trim().isNotEmpty) {
        return frb.parseLyrics(rawLyrics: pluginText);
      }
      final source = item.source;
      final onlineInfoJson = item.onlineInfoJson;
      if (source != null && onlineInfoJson != null) {
        return _fetchFromBuiltinSource(source, onlineInfoJson);
      }
      return '';
    }
    // 网盘曲目没有本地 DB 记录，也没有插件曲目 JSON：尽力按 歌名+歌手
    // 在已启用插件里检索同曲再取词；匹配不到则返回空（页面显示暂无歌词）。
    final cloudInfoJson = item.cloudInfoJson;
    if (cloudInfoJson != null && cloudInfoJson.isNotEmpty) {
      final cloud = await _fetchCloudSearchLyrics(item);
      return cloud;
    }
    final dbPath = await _ref.read(dbPathProvider.future);
    return frb.getSongLyricsPayload(dbPath: dbPath, path: item.path);
  }

  Future<String> _fetchCloudSearchLyrics(QueueItem item) async {
    final title = item.title.trim();
    if (title.isEmpty) return '';
    final artist = item.artist.trim();
    try {
      final engine = await _ref.read(pluginEngineProvider.future);
      final sources = (await engine.store.loadSources())
          .where((s) => s.enabled)
          .take(2)
          .toList();
      if (sources.isEmpty) return '';
      final service = PluginSearchService(engine, sources);
      final keyword = artist.isEmpty ? title : '$title $artist';
      final groups = await service.searchAll(keyword, limit: 5);
      String norm(String s) =>
          s.toLowerCase().replaceAll(RegExp(r'[\s（）()【】\[\]·・\-_~～]'), '');
      final t = norm(title);
      final artists = artist
          .split(RegExp(r'[/、,，&]'))
          .map(norm)
          .where((a) => a.isNotEmpty)
          .toSet();
      for (final (src, list) in groups) {
        for (final r in list) {
          if (norm(r.name) != t) continue;
          if (artists.isNotEmpty) {
            final hitArtists = r.singer
                .split(RegExp(r'[/、,，&]'))
                .map(norm)
                .toSet();
            if (hitArtists.intersection(artists).isEmpty) continue;
          }
          final q = service.toQueueItem(src, r);
          final payload = await fetchPayloadJson(q);
          if (payload.trim().isNotEmpty && payload.trim() != 'null') {
            return payload;
          }
        }
      }
    } catch (_) {
      // 检索失败按无歌词处理
    }
    return '';
  }

  Future<String> _fetchFromBuiltinSource(String source, String infoJson) async {
    try {
      // lx_lyric 链路固定原生实现；服务端签名配置可关闭该链路（关闭即返回空）
      if (fallbackMethodDisabled(kFallbackModuleLxLyric, 'fetchLyric')) {
        return '';
      }
      final raw = await frb.fetchLyricFromSource(
        source: source,
        songInfoJson: infoJson,
      );
      if (raw.isEmpty || raw == 'null') return '';
      final obj = decodeJsonMap(raw);
      String text = '';
      final lxlyric = obj['lxlyric'] as String? ?? '';
      final lyric = obj['lyric'] as String? ?? '';
      final tlyric = obj['tlyric'] as String? ?? '';
      if (lxlyric.trim().isNotEmpty) {
        text = lxlyric;
      } else if (lyric.trim().isNotEmpty) {
        text = tlyric.trim().isNotEmpty ? '$lyric\n$tlyric' : lyric;
      }
      if (text.trim().isEmpty) return '';
      return await frb.parseLyrics(rawLyrics: text);
    } catch (_) {
      return '';
    }
  }

  Future<String> _fetchPluginLyric(QueueItem item) async {
    Map<String, dynamic> parsed;
    try {
      parsed = decodeJsonMap(item.onlineSongJson ?? '');
    } catch (_) {
      return '';
    }
    final pluginId = parsed['pluginId'] as String?;
    if (pluginId == null || pluginId.isEmpty) return '';
    final sourceKey = parsed['source'] as String? ?? '';
    final musicInfo = asJsonMapOrNull(parsed['musicInfo']) ?? {};
    try {
      final engine = await _ref.read(pluginEngineProvider.future);
      final sources = await engine.store.loadSources();
      final matches = sources.where((s) => s.id == pluginId).toList();
      if (matches.isEmpty) return '';
      final res = await engine.getLyric(matches.first, sourceKey, musicInfo);
      if (res == null) return '';
      final mainText =
          (res['lxlyric'] ??
                  res['yrc'] ??
                  res['qrc'] ??
                  res['eslrc'] ??
                  res['lyric'])
              as String? ??
          '';
      if (mainText.trim().isEmpty) return '';
      final tlyric = (res['tlyric'] as String?)?.trim() ?? '';
      if (tlyric.isNotEmpty && !mainText.contains('tlyric')) {
        return '$mainText\n$tlyric';
      }
      return mainText;
    } catch (_) {
      return '';
    }
  }
}

String _keyOf(QueueItem item) {
  final onlineSongJson = item.onlineSongJson;
  return onlineSongJson != null && onlineSongJson.isNotEmpty
      ? 'online:${item.title}|${item.artist}'
      : item.path;
}

final lyricsRepositoryProvider = Provider<LyricsRepository>(
  LyricsRepository.new,
);

String _cleanLyricText(String raw) {
  if (raw.isEmpty) return '';
  String text = raw;
  text = text.replaceAll(
    RegExp(
      r'\[(ar|ti|al|by|offset|kuwo|kugou|hash|sign|qq|total|language|types):[^\]]*\]',
      caseSensitive: false,
    ),
    '',
  );
  text = text.replaceAll(RegExp(r'\(\d+,\d+(?:,\d+)?\)'), '');
  text = text.replaceAll(RegExp(r'\[\d+,\d+\]'), '');
  text = text.replaceAll(RegExp(r'<[^>]*>'), '');
  return text.trim();
}

List<LyricLine> parsePayload(String jsonStr) {
  final map = decodeJsonMap(jsonStr);
  final rawLines =
      (map['displayLines'] as List?) ??
      (map['display_lines'] as List?) ??
      (map['lines'] as List?) ??
      [];
  final lines = <LyricLine>[];
  for (final item in rawLines) {
    if (item is! Map<String, dynamic>) continue;
    double timeSec = 0.0;
    if (item['time'] is num) {
      timeSec = (item['time'] as num).toDouble();
    } else if (item['timeMs'] is num) {
      timeSec = (item['timeMs'] as num).toDouble() / 1000.0;
    } else if (item['startTime'] is num) {
      timeSec = (item['startTime'] as num).toDouble();
    } else if (item['startTimeMs'] is num) {
      timeSec = (item['startTimeMs'] as num).toDouble() / 1000.0;
    }

    double endTimeSec = 0.0;
    final rawEndTime = item['endTime'] ?? item['end_time'];
    if (rawEndTime is num) {
      endTimeSec = rawEndTime.toDouble();
    } else if (item['endTimeMs'] is num) {
      endTimeSec = (item['endTimeMs'] as num).toDouble() / 1000.0;
    }

    final text = _cleanLyricText((item['text'] as String?) ?? '');
    final rawTrans = item['translation'] as String?;
    final translation = rawTrans != null && rawTrans.trim().isNotEmpty
        ? _cleanLyricText(rawTrans)
        : null;
    final rawRomaji = (item['romaji'] as String?)?.trim();
    final romaji = (rawRomaji != null && rawRomaji.isNotEmpty)
        ? rawRomaji
        : null;

    final secondary = <String>[];
    final rawSecondary = item['secondary'] as List?;
    if (rawSecondary != null) {
      for (final s in rawSecondary) {
        if (s is String && s.trim().isNotEmpty) {
          secondary.add(_cleanLyricText(s));
        }
      }
    }

    final words = <LyricWord>[];
    final rawWords = item['words'] as List?;
    if (rawWords != null && rawWords.isNotEmpty) {
      for (final w in rawWords) {
        if (w is! Map<String, dynamic>) continue;
        final wText = _cleanLyricText((w['text'] as String?) ?? '');
        if (wText.isEmpty) continue;
        final wRomaji = (w['romaji'] as String?)?.trim();
        words.add(
          LyricWord(
            text: wText,
            start: (w['start'] as num?)?.toDouble() ?? 0.0,
            end: (w['end'] as num?)?.toDouble() ?? 0.0,
            romaji: (wRomaji != null && wRomaji.isNotEmpty) ? wRomaji : null,
          ),
        );
      }
    }

    if (text.isNotEmpty) {
      lines.add(
        LyricLine(
          timeMs: (timeSec * 1000).toInt(),
          endTimeMs: (endTimeSec * 1000).round(),
          text: text,
          translation: translation,
          romaji: romaji,
          words: words,
          secondary: secondary,
          speaker: (item['speaker'] as String?)?.trim().isNotEmpty == true
              ? (item['speaker'] as String).trim()
              : null,
          isBg: item['isBg'] == true,
          isDuet: item['isDuet'] == true,
          isDuetPartner: item['isDuetPartner'] == true,
        ),
      );
    }
  }
  return _normalizeBoundaries(lines);
}

List<LyricLine> _normalizeBoundaries(List<LyricLine> lines) {
  // 单点实现在 Rust core（normalize_line_boundaries），失败回退本地实现。
  try {
    final payload = lines
        .map(
          (l) => {
            'time_ms': l.timeMs,
            'end_ms': l.endTimeMs,
            'text': l.text,
            if (l.translation != null) 'translation': l.translation,
            if (l.romaji != null) 'romaji': l.romaji,
            'secondary': l.secondary,
            if (l.speaker != null) 'speaker': l.speaker,
            'isBg': l.isBg,
            'isDuet': l.isDuet,
            'isDuetPartner': l.isDuetPartner,
            'words': l.words
                .map(
                  (w) => {
                    'text': w.text,
                    'start': w.start,
                    'end': w.end,
                    if (w.romaji != null) 'romaji': w.romaji,
                  },
                )
                .toList(),
          },
        )
        .toList();
    final out = frb.normalizeLineBoundaries(linesJson: jsonEncode(payload));
    if (out != null) {
      final arr = decodeJsonList(out);
      return arr.whereType<Map>().map((m) {
        final rawWords = m['words'];
        return LyricLine(
          timeMs: (m['time_ms'] as num?)?.toInt() ?? 0,
          endTimeMs: (m['end_ms'] as num?)?.toInt() ?? 0,
          text: (m['text'] as String?) ?? '',
          translation: m['translation'] as String?,
          romaji: m['romaji'] as String?,
          words: rawWords is List
              ? rawWords
                    .whereType<Map>()
                    .map(
                      (w) => LyricWord(
                        text: (w['text'] as String?) ?? '',
                        start: (w['start'] as num?)?.toDouble() ?? 0.0,
                        end: (w['end'] as num?)?.toDouble() ?? 0.0,
                        romaji: w['romaji'] as String?,
                      ),
                    )
                    .toList()
              : const <LyricWord>[],
          secondary:
              (m['secondary'] as List?)?.whereType<String>().toList() ??
              const [],
          speaker: m['speaker'] as String?,
          isBg: m['isBg'] == true,
          isDuet: m['isDuet'] == true,
          isDuetPartner: m['isDuetPartner'] == true,
        );
      }).toList();
    }
  } catch (_) {
    // 测试环境或 native 库未加载：走本地实现
  }
  return _normalizeBoundariesLocal(lines);
}

List<LyricLine> _normalizeBoundariesLocal(List<LyricLine> lines) {
  final result = <LyricLine>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final startMs = line.timeMs.toDouble();
    final nextStartMs = i + 1 < lines.length
        ? lines[i + 1].timeMs.toDouble()
        : double.infinity;

    var endMs = line.endTimeMs.toDouble();
    if (endMs <= startMs) {
      if (nextStartMs.isFinite) {
        final gap = nextStartMs - startMs;
        final leadIn = gap < 1200.0 ? gap * 0.25 : 300.0;
        endMs = nextStartMs - leadIn;
      } else {
        endMs = startMs + 5000;
      }
    }
    endMs = endMs < startMs + 40 ? startMs + 40 : endMs;

    final words = <LyricWord>[];
    for (var j = 0; j < line.words.length; j++) {
      final w = line.words[j];
      final wStartMs = w.start * 1000.0;
      var wEndMs = w.end * 1000.0;
      if (j + 1 < line.words.length) {
        wEndMs = math.min(wEndMs, line.words[j + 1].start * 1000.0);
      }
      wEndMs = math.min(wEndMs, endMs);
      wEndMs = math.max(wEndMs, wStartMs + 20);

      final chars = w.text.runes.toList();
      if (chars.length > 1) {
        final durMs = (wEndMs - wStartMs) / chars.length;
        for (var c = 0; c < chars.length; c++) {
          words.add(
            LyricWord(
              text: String.fromCharCode(chars[c]),
              start: (wStartMs + durMs * c) / 1000.0,
              end: (wStartMs + durMs * (c + 1)) / 1000.0,
              romaji: c == 0 ? w.romaji : null,
            ),
          );
        }
      } else {
        words.add(
          LyricWord(
            text: w.text,
            start: wStartMs / 1000.0,
            end: wEndMs / 1000.0,
            romaji: w.romaji,
          ),
        );
      }
    }

    result.add(
      LyricLine(
        timeMs: line.timeMs,
        endTimeMs: endMs.round(),
        text: line.text,
        translation: line.translation,
        romaji: line.romaji,
        words: words,
        secondary: line.secondary,
        speaker: line.speaker,
        isBg: line.isBg,
        isDuet: line.isDuet,
        isDuetPartner: line.isDuetPartner,
      ),
    );
  }
  return result;
}
