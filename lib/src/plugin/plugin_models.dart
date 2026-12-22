import '../core/json_parse.dart';
import '../i18n/i18n.dart';

/// 插件脚本格式枚举（lx/musicfree/baka/anime）。
enum PluginFormat {
  lx('lx'),
  musicfree('musicfree'),
  baka('baka'),
  anime('anime');

  final String value;
  const PluginFormat(this.value);

  static PluginFormat fromValue(String? v) {
    switch (v) {
      case 'musicfree':
        return PluginFormat.musicfree;
      case 'baka':
        return PluginFormat.baka;
      case 'anime':
        return PluginFormat.anime;
      default:
        return PluginFormat.lx;
    }
  }
}

extension PluginFormatX on PluginFormat {
  /// MF 兼容格式（musicfree / baka / anime 共用同一套通用调用链）
  bool get usesMfSandbox =>
      this == PluginFormat.musicfree ||
      this == PluginFormat.baka ||
      this == PluginFormat.anime;
}

/// songJson.format 字符串版兼容判断（musicfree / baka / anime 同链路）
bool usesMfSandboxValue(String? v) =>
    v == 'musicfree' || v == 'baka' || v == 'anime';

/// 已安装插件来源模型（格式、状态、版本与 metadata）。
class PluginSource {
  final String id;
  final String name;
  final PluginFormat format;
  final String version;
  final String author;
  final String description;
  final String filePath;
  final String sourceUrl;
  final int importedAt;
  bool enabled;
  bool updateAvailable;
  final List<String> sources;
  final bool isBuiltin;
  final int? sortOrder;

  PluginSource({
    required this.id,
    required this.name,
    required this.format,
    this.version = '',
    this.author = '',
    this.description = '',
    this.filePath = '',
    this.sourceUrl = '',
    required this.importedAt,
    this.enabled = true,
    this.updateAvailable = false,
    this.sources = const [],
    this.isBuiltin = false,
    this.sortOrder,
  });

  PluginSource copyWith({
    bool? enabled,
    bool? updateAvailable,
    String? version,
    List<String>? sources,
    int? sortOrder,
    bool clearSortOrder = false,
  }) {
    return PluginSource(
      id: id,
      name: name,
      format: format,
      version: version ?? this.version,
      author: author,
      description: description,
      filePath: filePath,
      sourceUrl: sourceUrl,
      importedAt: importedAt,
      enabled: enabled ?? this.enabled,
      updateAvailable: updateAvailable ?? this.updateAvailable,
      sources: sources ?? this.sources,
      isBuiltin: isBuiltin,
      sortOrder: clearSortOrder ? null : (sortOrder ?? this.sortOrder),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'format': format.value,
    'version': version,
    'author': author,
    'description': description,
    'filePath': filePath,
    'sourceUrl': sourceUrl,
    'importedAt': importedAt,
    'enabled': enabled,
    'updateAvailable': updateAvailable,
    'sources': sources,
    'isBuiltin': isBuiltin,
    'sortOrder': sortOrder,
  };

  factory PluginSource.fromJson(Map<String, dynamic> json) => PluginSource(
    id: jsonString(json['id']),
    name: jsonStringOrNull(json['name']) ?? '',
    format: PluginFormat.fromValue(jsonStringOrNull(json['format'])),
    version: jsonStringOrNull(json['version']) ?? '',
    author: jsonStringOrNull(json['author']) ?? '',
    description: jsonStringOrNull(json['description']) ?? '',
    filePath: jsonStringOrNull(json['filePath']) ?? '',
    sourceUrl: jsonStringOrNull(json['sourceUrl']) ?? '',
    importedAt: jsonNumOrNull(json['importedAt'])?.toInt() ?? 0,
    enabled: jsonBoolOrNull(json['enabled']) ?? true,
    updateAvailable: jsonBoolOrNull(json['updateAvailable']) ?? false,
    sources: jsonListOrNull(json['sources'])?.cast<String>() ?? const [],
    isBuiltin: jsonBoolOrNull(json['isBuiltin']) ?? false,
    sortOrder: jsonNumOrNull(json['sortOrder'])?.toInt(),
  );
}

List<PluginSource> sortPluginSources(List<PluginSource> sources) {
  final indexed = <(PluginSource, int)>[];
  for (var i = 0; i < sources.length; i++) {
    indexed.add((sources[i], i));
  }
  indexed.sort((x, y) {
    final cmp = (x.$1.sortOrder ?? 0).compareTo(y.$1.sortOrder ?? 0);
    if (cmp != 0) return cmp;
    return x.$2.compareTo(y.$2);
  });
  return indexed.map((e) => e.$1).toList();
}

/// 插件引擎返回日志条目。
class EngineLog {
  final String level;
  final String message;
  final int callId;

  EngineLog({required this.level, required this.message, required this.callId});

  factory EngineLog.fromJson(Map<String, dynamic> json) => EngineLog(
    level: jsonStringOrNull(json['level']) ?? 'log',
    message: jsonStringOrNull(json['message']) ?? '',
    callId: jsonNumOrNull(json['callId'])?.toInt() ?? 0,
  );
}

/// LX 插件自报更新（updateAlert）载荷（Rust 沙箱桥校验后随 load/call 结果送达）。
class LxUpdateAlertPayload {
  final String pluginId;
  final String log;
  final String? updateUrl;

  const LxUpdateAlertPayload({
    required this.pluginId,
    required this.log,
    this.updateUrl,
  });

  /// 会话内去重指纹。
  String get fingerprint => '$pluginId|$log|$updateUrl';

  factory LxUpdateAlertPayload.fromMap(Map<String, dynamic> json) =>
      LxUpdateAlertPayload(
        pluginId: (json['pluginId'] ?? '').toString(),
        log: (json['log'] ?? '').toString(),
        updateUrl: json['updateUrl']?.toString(),
      );
}

List<LxUpdateAlertPayload> _parseLxUpdateAlerts(dynamic raw) {
  if (raw is! List) return const [];
  return [
    for (final e in raw)
      if (e is Map) LxUpdateAlertPayload.fromMap(Map<String, dynamic>.from(e)),
  ];
}

/// 插件引擎加载结果。
class EngineLoadResult {
  final bool ok;
  final String? error;
  final Map<String, dynamic>? metadata;
  final List<EngineLog> logs;
  final List<LxUpdateAlertPayload> lxUpdateAlerts;

  EngineLoadResult({
    required this.ok,
    this.error,
    this.metadata,
    this.logs = const [],
    this.lxUpdateAlerts = const [],
  });

  factory EngineLoadResult.fromJson(Map<String, dynamic> json) =>
      EngineLoadResult(
        ok: jsonBoolOrNull(json['ok']) ?? false,
        error: jsonStringOrNull(json['error']),
        metadata: json['metadata'] is Map<String, dynamic>
            ? jsonMapFrom(json['metadata'])
            : null,
        logs:
            jsonListOrNull(
              json['logs'],
            )?.map((e) => EngineLog.fromJson(asJsonMap(e))).toList() ??
            const [],
        lxUpdateAlerts: _parseLxUpdateAlerts(json['lxUpdateAlerts']),
      );

  static EngineLoadResult fromJsonString(String json) {
    try {
      return EngineLoadResult.fromJson(decodeJsonMap(json));
    } catch (_) {
      // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
      return EngineLoadResult(ok: false, error: tr('引擎返回解析失败'));
    }
  }
}

/// 插件引擎调用结果。
class EngineCallResult {
  final bool ok;
  final String? error;
  final dynamic data;
  final List<EngineLog> logs;
  final List<LxUpdateAlertPayload> lxUpdateAlerts;

  EngineCallResult({
    required this.ok,
    this.error,
    this.data,
    this.logs = const [],
    this.lxUpdateAlerts = const [],
  });

  factory EngineCallResult.fromJson(Map<String, dynamic> json) =>
      EngineCallResult(
        ok: jsonBoolOrNull(json['ok']) ?? false,
        error: jsonStringOrNull(json['error']),
        data: json['data'],
        logs:
            jsonListOrNull(
              json['logs'],
            )?.map((e) => EngineLog.fromJson(asJsonMap(e))).toList() ??
            const [],
        lxUpdateAlerts: _parseLxUpdateAlerts(json['lxUpdateAlerts']),
      );

  static EngineCallResult fromJsonString(String json) {
    try {
      return EngineCallResult.fromJson(decodeJsonMap(json));
    } catch (_) {
      // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
      return EngineCallResult(ok: false, error: tr('引擎返回解析失败'));
    }
  }
}

/// LX 插件脚本源信息。
class LxSourceInfo {
  final String type;
  final String? name;
  final List<String> actions;
  final List<String> qualitys;

  LxSourceInfo({
    required this.type,
    this.name,
    this.actions = const [],
    this.qualitys = const [],
  });

  factory LxSourceInfo.fromJson(Map<String, dynamic> json) => LxSourceInfo(
    type: jsonStringOrNull(json['type']) ?? 'music',
    name: jsonStringOrNull(json['name']),
    actions: jsonListOrNull(json['actions'])?.cast<String>() ?? const [],
    qualitys: jsonListOrNull(json['qualitys'])?.cast<String>() ?? const [],
  );
}

/// LX 插件初始化信息。
class LxInitInfo {
  final Map<String, LxSourceInfo> sources;

  LxInitInfo({this.sources = const {}});

  factory LxInitInfo.fromJson(Map<String, dynamic> json) {
    final raw = json['sources'];
    final map = <String, LxSourceInfo>{};
    if (raw is Map) {
      raw.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          map[key.toString()] = LxSourceInfo.fromJson(value);
        }
      });
    }
    return LxInitInfo(sources: map);
  }
}

/// 插件搜索结果（在线歌曲条目）。
class PluginSearchResult {
  final String name;
  final String singer;
  final String albumName;
  final String? albumId;
  final String songmid;
  final String source;
  final String interval;
  final String? img;
  final String? hash;
  final String? strMediaMid;
  final dynamic songId;
  final String? albumMid;
  final String? copyrightId;
  final List<Map<String, dynamic>> types;
  final Map<String, dynamic>? lxTypes;
  final Map<String, dynamic>? rawData;

  PluginSearchResult({
    required this.name,
    required this.singer,
    required this.albumName,
    this.albumId,
    required this.songmid,
    required this.source,
    this.interval = '',
    this.img,
    this.hash,
    this.strMediaMid,
    this.songId,
    this.albumMid,
    this.copyrightId,
    this.types = const [],
    this.lxTypes,
    this.rawData,
  });

  PluginSearchResult copyWith({String? interval, String? img}) =>
      PluginSearchResult(
        name: name,
        singer: singer,
        albumName: albumName,
        albumId: albumId,
        songmid: songmid,
        source: source,
        interval: interval ?? this.interval,
        img: img ?? this.img,
        hash: hash,
        strMediaMid: strMediaMid,
        songId: songId,
        albumMid: albumMid,
        copyrightId: copyrightId,
        types: types,
        lxTypes: lxTypes,
        rawData: rawData,
      );

  Map<String, dynamic> toJson() => {
    'name': name,
    'singer': singer,
    'albumName': albumName,
    'albumId': albumId,
    'songmid': songmid,
    'source': source,
    'interval': interval,
    'img': img,
    'hash': hash,
    'strMediaMid': strMediaMid,
    'songId': songId,
    'albumMid': albumMid,
    'copyrightId': copyrightId,
    'types': types,
    '_types': lxTypes,
    'rawData': rawData,
  };

  factory PluginSearchResult.fromJson(
    Map<String, dynamic> json,
  ) => PluginSearchResult(
    name: jsonStringOrNull(json['name']) ?? '',
    singer: jsonStringOrNull(json['singer']) ?? '',
    albumName: jsonStringOrNull(json['albumName']) ?? '',
    albumId: jsonStringOrNull(json['albumId']),
    songmid: jsonStringOrNull(json['songmid']) ?? '',
    source: jsonStringOrNull(json['source']) ?? '',
    interval: jsonStringOrNull(json['interval']) ?? '',
    img: jsonStringOrNull(json['img']),
    hash: jsonStringOrNull(json['hash']),
    strMediaMid: jsonStringOrNull(json['strMediaMid']),
    songId: json['songId'],
    albumMid: jsonStringOrNull(json['albumMid']),
    copyrightId: jsonStringOrNull(json['copyrightId']),
    types: jsonListOrNull(json['types'])?.map(jsonMapFrom).toList() ?? const [],
    lxTypes: json['_types'] is Map ? jsonMapFrom(json['_types']) : null,
    rawData: json['rawData'] is Map ? jsonMapFrom(json['rawData']) : null,
  );
}
