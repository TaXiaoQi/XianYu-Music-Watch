// 腕上端持久化设置不可变模型（纯数据，被 core/settings_backend 与
// settings.dart 的状态管理共享；不依赖任何服务/UI）。

/// 本地曲库扫描支持的音频格式（与桌面/移动端保持一致）。
const kSupportedScanFormats = [
  'flac',
  'mp3',
  'wav',
  'aac',
  'm4a',
  'ogg',
  'opus',
  'aiff',
  'dsf',
  'dff',
  'ape',
  'wv',
  'qmc',
];

/// 功能页入口 id 与默认顺序（当前磁盘默认：账号 → 每日推荐 → 音源榜单 →
/// 收藏 → 歌单 → 本地音乐 → 搜索 → 设置；对齐桌面端「侧边栏管理」的
/// DEFAULT_SIDEBAR_ORDER 设计）
const kDefaultHubEntryOrder = <String>[
  'account',
  'daily',
  'toplist',
  'favorites',
  'playlists',
  'local',
  'search',
  'settings',
];

/// 腕上端持久化设置模型。
///
/// 所有字段均带默认值，可在未加载持久化数据时作为安全兜底；字段通过
/// [copyWith] 做不可变更新，由 [SettingsNotifier] 串行落盘并镜像到 Rust
/// 统一设置后端、云同步与备份。
class AppSettings {
  const AppSettings({
    this.volume = 1.0,
    this.playMode = 0,
    this.playbackSpeed = 1.0,
    this.keepScreenOn = true,
    this.libraryMinDurationSeconds = 0,
    this.libraryMinFileSizeMb = 0,
    this.scanFormats = kSupportedScanFormats,
    this.watchLinkageEnabled = true,
    this.onlineQuality = '320k',
    this.showLyricsTranslation = true,
    this.lyricFontSize = 1,
    this.lyricOffsetMs = 0,
    this.onlineFailureBehavior = 'autoswitch',
    this.streamCacheSizeMB = 200,
    this.autoResumeAfterInterruption = true,
    this.showRealQualitySizes = false,
    this.language = 'system',
    this.hubEntryOrder = kDefaultHubEntryOrder,
  });

  final double volume;
  final int playMode;

  final double playbackSpeed;
  final bool keepScreenOn;
  final int libraryMinDurationSeconds;

  /// 曲库最小文件大小（MB），0 表示不按体积过滤。
  final double libraryMinFileSizeMb;
  final List<String> scanFormats;

  final bool watchLinkageEnabled;

  final String onlineQuality;

  final bool showLyricsTranslation;

  final int lyricFontSize;

  final int lyricOffsetMs;

  final String onlineFailureBehavior;

  final int streamCacheSizeMB;

  final bool autoResumeAfterInterruption;

  /// 音质菜单真实体积探测+全档位预解析开关（默认关：仅按需解析，
  /// 避免每首歌对音源多发 5~8 次请求）
  final bool showRealQualitySizes;

  /// 'system' | 'zhCN' | 'zhTW' | 'en'
  final String language;

  /// 功能页（独立模式首页）入口显示顺序，元素为 kDefaultHubEntryOrder 的 id
  final List<String> hubEntryOrder;

  /// 返回替换部分字段后的新设置对象（其余字段保持当前值）。
  AppSettings copyWith({
    double? volume,
    int? playMode,
    double? playbackSpeed,
    bool? keepScreenOn,
    int? libraryMinDurationSeconds,
    double? libraryMinFileSizeMb,
    List<String>? scanFormats,
    bool? watchLinkageEnabled,
    String? onlineQuality,
    bool? showLyricsTranslation,
    int? lyricFontSize,
    int? lyricOffsetMs,
    String? onlineFailureBehavior,
    int? streamCacheSizeMB,
    bool? autoResumeAfterInterruption,
    bool? showRealQualitySizes,
    String? language,
    List<String>? hubEntryOrder,
  }) {
    return AppSettings(
      volume: volume ?? this.volume,
      playMode: playMode ?? this.playMode,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      libraryMinDurationSeconds:
          libraryMinDurationSeconds ?? this.libraryMinDurationSeconds,
      libraryMinFileSizeMb: libraryMinFileSizeMb ?? this.libraryMinFileSizeMb,
      scanFormats: scanFormats ?? this.scanFormats,
      watchLinkageEnabled: watchLinkageEnabled ?? this.watchLinkageEnabled,
      onlineQuality: onlineQuality ?? this.onlineQuality,
      showLyricsTranslation:
          showLyricsTranslation ?? this.showLyricsTranslation,
      lyricFontSize: lyricFontSize ?? this.lyricFontSize,
      lyricOffsetMs: lyricOffsetMs ?? this.lyricOffsetMs,
      onlineFailureBehavior:
          onlineFailureBehavior ?? this.onlineFailureBehavior,
      streamCacheSizeMB: streamCacheSizeMB ?? this.streamCacheSizeMB,
      autoResumeAfterInterruption:
          autoResumeAfterInterruption ?? this.autoResumeAfterInterruption,
      showRealQualitySizes: showRealQualitySizes ?? this.showRealQualitySizes,
      language: language ?? this.language,
      hubEntryOrder: hubEntryOrder ?? this.hubEntryOrder,
    );
  }
}
