import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../core/application_logger.dart';
import '../core/json_parse.dart';
import '../core/settings.dart';
import '../favorites/favorites_provider.dart';
import '../i18n/i18n.dart';
import '../plugin/plugin_models.dart';
import '../plugin/plugin_provider.dart';
import '../sync/playlist_store.dart';

const _kBackupSchema = 'xianyu-music.app-backup';
const _kBackupVersion = 2;

/// 与移动端备份一致的平台标记/设置槽位。
const kBackupPlatformWatch = 'watch';

/// 腕上端备份导出服务，产出与移动端兼容的 `xianyu-music.app-backup` v2 结构，
/// 方便在手机端保存后仍可被手机端导入。
class WatchBackupService {
  const WatchBackupService(this._ref);

  final Ref _ref;

  Future<String> exportJson() async {
    // 收藏
    final favorites = _ref
        .read(favoritesProvider)
        .entries
        .map((e) => e.toJson())
        .toList();

    // 歌单（云端歌单存储）
    final playlists = <Map<String, dynamic>>[];
    for (final p in await CloudPlaylistStore.loadAll()) {
      playlists.add({
        'cloudId': p.cloudId,
        'name': p.name,
        'songs': p.songs.map((e) => e.toJson()).toList(),
        if (p.sourcePluginId != null) 'sourcePluginId': p.sourcePluginId,
        if (p.sourceUrl != null) 'sourceUrl': p.sourceUrl,
        if (p.sourceRaw != null) 'sourceRaw': p.sourceRaw,
      });
    }

    // 插件（非内置）
    final plugins = <Map<String, dynamic>>[];
    try {
      final engine = await _ref.read(pluginEngineProvider.future);
      final sources = await engine.store.loadSources();
      for (final source in sources) {
        if (source.isBuiltin) continue;
        final script = await engine.store.readScript(source.id);
        if (script == null || script.isEmpty) continue;
        plugins.add({'source': source.toJson(), 'script': script});
      }
    } catch (e) {
      AppLog.warn('backup', '备份收集插件数据失败: $e');
    }

    // 设置写入 watch 槽位，移动端/桌面端预留空位互不影响。
    final settings = _ref.read(settingsProvider).valueOrNull;

    final backup = {
      'schema': _kBackupSchema,
      'version': _kBackupVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'platform': kBackupPlatformWatch,
      'data': <String, dynamic>{
        'playlists': playlists,
        'favorites': favorites,
        'favoriteCollections': <Map<String, dynamic>>[],
        'plugins': plugins,
        // 腕上端无独立的历史播放列表，预留空以兼容迁移端。
        'recentHistory': <Map<String, dynamic>>[],
        // 设置按端分槽：本端只写自己的槽位。
        'settings': {
          'desktop': null,
          'mobile': null,
          kBackupPlatformWatch: settings != null
              ? _settingsToJson(settings)
              : null,
        },
      },
    };
    return const JsonEncoder.withIndent('  ').convert(backup);
  }

  /// 从备份 JSON 恢复腕上端本机数据（收藏/歌单/插件 + watch 槽位设置）。
  /// 返回各分类写入数量。仅写本端（watch）设置槽位，不影响 mobile/desktop。
  Future<Map<String, int>> importJson(String json) async {
    final dynamic data;
    try {
      data = jsonDecode(json);
    } catch (_) {
      // 解析兜底：统一转为用户可读的格式错误抛出
      throw FormatException(tr('文件不是有效的 JSON 格式'));
    }
    if (data is! Map || data['schema'] != _kBackupSchema) {
      throw FormatException(tr('无法识别的备份格式'));
    }
    final inner = data['data'];
    if (inner is! Map) {
      throw FormatException(tr('备份文件数据结构无效'));
    }
    final map = inner.cast<String, dynamic>();

    var favorites = 0;
    var playlists = 0;
    var plugins = 0;
    var settingsApplied = 0;

    // 收藏：按 path 去重合并，不覆盖本端已有收藏。
    final favManager = _ref.read(favoritesProvider.notifier);
    for (final raw in (jsonListOrNull(map['favorites']) ?? [])) {
      if (raw is! Map) continue;
      try {
        final e = FavoriteEntry.fromJson(raw.cast<String, dynamic>());
        if (e.path.isNotEmpty && await favManager.addIfAbsent(e)) {
          favorites++;
        }
      } catch (_) {
        // 解析兜底：跳过损坏的收藏条目
      }
    }

    // 歌单：按歌单名去重合并；历史备份缺 cloudId 时补发唯一 ID，
    // 避免多条歌单共享空 id 导致后续编辑互相覆盖。
    final incoming = <CloudPlaylist>[];
    var importedSeq = 0;
    for (final raw in (jsonListOrNull(map['playlists']) ?? [])) {
      if (raw is! Map) continue;
      final parsed = CloudPlaylist.fromJson(raw.cast<String, dynamic>());
      final pl = parsed.cloudId.isEmpty
          ? parsed.copyWith(
              cloudId:
                  'local-${DateTime.now().microsecondsSinceEpoch}-'
                  '${importedSeq++}',
            )
          : parsed;
      if (pl.songs.isNotEmpty) incoming.add(pl);
    }
    if (incoming.isNotEmpty) {
      final existing = await CloudPlaylistStore.loadAll();
      final knownNames = existing.map((p) => p.name).toSet();
      for (final pl in incoming) {
        if (knownNames.contains(pl.name)) continue;
        existing.add(pl);
        knownNames.add(pl.name);
        playlists++;
      }
      await CloudPlaylistStore.saveAll(existing);
    }

    // 插件：脚本相同则跳过，缺失则安装。
    try {
      final manager = _ref.read(pluginManagerProvider.notifier);
      for (final raw in (jsonListOrNull(map['plugins']) ?? [])) {
        if (raw is! Map) continue;
        final entry = raw.cast<String, dynamic>();
        final script = jsonStringOrNull(entry['script']) ?? '';
        final sourceRaw = entry['source'];
        if (script.trim().isEmpty || sourceRaw is! Map) continue;
        try {
          final source = PluginSource.fromJson(
            sourceRaw.cast<String, dynamic>(),
          );
          await manager.installFromScript(
            script,
            nameOverride: source.name.isNotEmpty ? source.name : null,
            versionOverride: source.version.isNotEmpty ? source.version : null,
          );
          plugins++;
        } catch (e) {
          AppLog.warn('backup', '恢复插件失败: $e');
        }
      }
    } catch (e) {
      AppLog.warn('backup', '恢复插件数据失败: $e');
    }

    // 设置：写入 watch 槽位。
    final settings = map['settings'];
    if (settings is Map) {
      final slot = settings[kBackupPlatformWatch];
      if (slot is Map) {
        try {
          final current = _ref.read(settingsProvider).valueOrNull;
          if (current != null) {
            final restored = _settingsFromJson(
              current,
              slot.cast<String, dynamic>(),
            );
            await _ref.read(settingsProvider.notifier).saveAll(restored);
            settingsApplied = 1;
          }
        } catch (e) {
          AppLog.warn('backup', '恢复设置失败: $e');
        }
      }
    }

    return {
      'favorites': favorites,
      'playlists': playlists,
      'plugins': plugins,
      'settings': settingsApplied,
    };
  }

  Map<String, dynamic> _settingsToJson(AppSettings s) => {
    'volume': s.volume,
    'playMode': s.playMode,
    'playbackSpeed': s.playbackSpeed,
    'keepScreenOn': s.keepScreenOn,
    'libraryMinDurationSeconds': s.libraryMinDurationSeconds,
    'libraryMinFileSizeMb': s.libraryMinFileSizeMb,
    'scanFormats': s.scanFormats,
    'watchLinkageEnabled': s.watchLinkageEnabled,
    'onlineQuality': s.onlineQuality,
    'showLyricsTranslation': s.showLyricsTranslation,
    'lyricFontSize': s.lyricFontSize,
    'lyricOffsetMs': s.lyricOffsetMs,
    'onlineFailureBehavior': s.onlineFailureBehavior,
    'streamCacheSizeMB': s.streamCacheSizeMB,
    'autoResumeAfterInterruption': s.autoResumeAfterInterruption,
    'showRealQualitySizes': s.showRealQualitySizes,
    'language': s.language,
    'hubEntryOrder': s.hubEntryOrder,
  };

  AppSettings _settingsFromJson(AppSettings fallback, Map<String, dynamic> j) {
    int? asInt(String k) => j[k] is num ? jsonNum(j[k]).toInt() : null;
    bool? asBool(String k) => j[k] is bool ? jsonBool(j[k]) : null;
    double? asDouble(String k) => j[k] is num ? jsonNum(j[k]).toDouble() : null;
    String? asStr(String k) => j[k] is String ? jsonString(j[k]) : null;
    // 排序表丢失/含脏数据时回落并归一化，不因非字符串元素让整槽设置恢复失败
    final hubOrder = j['hubEntryOrder'] is List
        ? normalizeHubEntryOrder(
            jsonList(j['hubEntryOrder']).whereType<String>().toList(),
          )
        : null;
    final rawFormats = j['scanFormats'];
    final formats = rawFormats is List
        ? rawFormats
              .whereType<String>()
              .where(kSupportedScanFormats.contains)
              .toList()
        : null;
    final rawBehavior = asStr('onlineFailureBehavior');
    final behavior =
        rawBehavior != null &&
            const {'autoswitch', 'skip', 'stop'}.contains(rawBehavior)
        ? rawBehavior
        : null;
    final rawLanguage = asStr('language');
    final language =
        rawLanguage != null &&
            const {'system', 'zhCN', 'zhTW', 'en'}.contains(rawLanguage)
        ? rawLanguage
        : null;
    return fallback.copyWith(
      volume: asDouble('volume')?.clamp(0.0, 1.0),
      playMode: asInt('playMode')?.clamp(0, 2),
      playbackSpeed: asDouble('playbackSpeed')?.clamp(0.5, 3.0),
      keepScreenOn: asBool('keepScreenOn'),
      libraryMinDurationSeconds: asInt(
        'libraryMinDurationSeconds',
      )?.clamp(0, 86400),
      libraryMinFileSizeMb: asDouble(
        'libraryMinFileSizeMb',
      )?.clamp(0.0, 1024.0),
      scanFormats: formats,
      watchLinkageEnabled: asBool('watchLinkageEnabled'),
      onlineQuality: asStr('onlineQuality'),
      showLyricsTranslation: asBool('showLyricsTranslation'),
      lyricFontSize: asInt('lyricFontSize')?.clamp(0, 3),
      lyricOffsetMs: asInt('lyricOffsetMs')?.clamp(-100, 100),
      onlineFailureBehavior: behavior,
      streamCacheSizeMB: asInt('streamCacheSizeMB')?.clamp(0, 2000),
      autoResumeAfterInterruption: asBool('autoResumeAfterInterruption'),
      showRealQualitySizes: asBool('showRealQualitySizes'),
      language: language,
      hubEntryOrder: hubOrder,
    );
  }
}

/// 生成带时间戳的备份文件名，与移动端同一命名风格。
String watchBackupFileName() {
  final now = DateTime.now();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return 'xianyu-backup-${now.year}-$m-$d.json';
}

/// 将备份 JSON 写入腕上端应用文档目录，返回完整路径；失败抛出异常。
Future<String> writeWatchBackupFileLocal(String json) async {
  final dir = await getApplicationDocumentsDirectory();
  final file = File(
    '${dir.path}/xianyu_watch_backups/${watchBackupFileName()}',
  );
  await file.writeAsString(json, flush: true);
  return file.path;
}

/// 读取腕上端文档目录下最新的备份文件内容；不存在则返回 null。
Future<String?> readLatestLocalBackupFile() async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/xianyu_watch_backups');
    if (!await folder.exists()) return null;
    final files = <({File file, DateTime modified})>[];
    await for (final e in folder.list()) {
      if (e is! File || !e.path.endsWith('.json')) continue;
      try {
        files.add((file: e, modified: await e.lastModified()));
      } catch (err) {
        AppLog.warn('backup', '读取本地备份信息失败: $err');
      }
    }
    if (files.isEmpty) return null;
    files.sort((a, b) => b.modified.compareTo(a.modified));
    return await files.first.file.readAsString();
  } catch (e) {
    AppLog.warn('backup', '读取本地备份文件失败: $e');
    return null;
  }
}

/// 本地备份文件存储：封装文档目录读写，供设置页通过 provider 注入。
class WatchBackupStorage {
  const WatchBackupStorage();

  /// 写入一份本地备份，返回完整文件路径。
  Future<String> save(String json) => writeWatchBackupFileLocal(json);

  /// 读取最新的本地备份；不存在时返回 null。
  Future<String?> readLatest() => readLatestLocalBackupFile();
}

/// 本地备份存储 provider。
final watchBackupStorageProvider = Provider<WatchBackupStorage>(
  (ref) => const WatchBackupStorage(),
);

final watchBackupProvider = Provider<WatchBackupService>(
  WatchBackupService.new,
);
