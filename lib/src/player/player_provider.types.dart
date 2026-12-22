part of 'player_provider.dart';

/// 播放队列条目模型（本地/在线/网盘统一表示）。
class QueueItem {
  final String path;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String? coverPath;
  final String? onlineSongJson;
  final String? coverUrl;
  final String? onlineQuality;
  final String? source;
  final String? onlineInfoJson;
  final bool fromDailyRecommend;

  /// 网盘播放上下文（CloudPlayContext JSON），仅网盘曲目携带
  final String? cloudInfoJson;
  const QueueItem({
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    this.durationMs = 0,
    this.coverPath,
    this.onlineSongJson,
    this.coverUrl,
    this.onlineQuality,
    this.source,
    this.onlineInfoJson,
    this.fromDailyRecommend = false,
    this.cloudInfoJson,
  });

  /// 网盘曲目（cloud:// 播放标识 + cloudInfoJson 上下文）
  bool get isCloud => path.startsWith('cloud://') && cloudInfoJson != null;

  QueueItem copyWith({
    String? coverPath,
    String? coverUrl,
    String? onlineSongJson,
  }) => QueueItem(
    path: path,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    coverPath: coverPath ?? this.coverPath,
    coverUrl: coverUrl ?? this.coverUrl,
    onlineSongJson: onlineSongJson ?? this.onlineSongJson,
    onlineQuality: onlineQuality,
    source: source,
    onlineInfoJson: onlineInfoJson,
    fromDailyRecommend: fromDailyRecommend,
    cloudInfoJson: cloudInfoJson,
  );
}

/// 播放状态快照（队列/当前曲目/进度/音质/错误等）。
class PlaybackState {
  final QueueItem? current;
  final List<QueueItem> queue;
  final int queueIndex;
  final bool isPlaying;
  final double position;
  final double duration;
  final int playMode;
  final double speed;
  final String? error;

  /// 当前实际生效的在线音质（探测解析后的真实档位）
  final String? currentQuality;

  /// 音质菜单当前展示的档位（探测推进中会逐步补全）
  final List<String> availableQualities;

  /// 音质菜单探测是否进行中
  final bool qualityMenuProbing;

  /// 在线起播解析中（等直链/换源期间 UI 显示加载态）
  final bool resolving;

  /// 播放位置代次：seek / 切歌时自增，供听歌时长统计识别「非正常推进」
  final int positionEpoch;
  const PlaybackState({
    this.current,
    this.queue = const [],
    this.queueIndex = -1,
    this.isPlaying = false,
    this.position = 0,
    this.duration = 0,
    this.playMode = 0,
    this.speed = 1.0,
    this.error,
    this.currentQuality,
    this.availableQualities = const [],
    this.qualityMenuProbing = false,
    this.resolving = false,
    this.positionEpoch = 0,
  });

  PlaybackState copyWith({
    QueueItem? current,
    List<QueueItem>? queue,
    int? queueIndex,
    bool? isPlaying,
    double? position,
    double? duration,
    int? playMode,
    double? speed,
    Object? error = _noChange,
    String? currentQuality,
    List<String>? availableQualities,
    bool? qualityMenuProbing,
    bool? resolving,
    int? positionEpoch,
  }) {
    return PlaybackState(
      current: current ?? this.current,
      queue: queue ?? this.queue,
      queueIndex: queueIndex ?? this.queueIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      playMode: playMode ?? this.playMode,
      speed: speed ?? this.speed,
      error: error == _noChange ? this.error : jsonStringOrNull(error),
      currentQuality: currentQuality ?? this.currentQuality,
      availableQualities: availableQualities ?? this.availableQualities,
      qualityMenuProbing: qualityMenuProbing ?? this.qualityMenuProbing,
      resolving: resolving ?? this.resolving,
      positionEpoch: positionEpoch ?? this.positionEpoch,
    );
  }
}

const Object _noChange = Object();

/// 云端歌曲入队（playlist_store 不再依赖 player 层，收敛为 extension）。
extension CloudSongQueueItem on CloudSong {
  QueueItem toQueueItem() {
    // 网盘条目：CloudPlaylist 不携带 cloudInfoJson，凭自描述 path 反解
    // 出播放上下文即可复用网盘直链管线（与移动端 importedSongToQueueItem 同构）
    if (path.startsWith('cloud://')) {
      final ctx = CloudPlayContext.fromPath(path);
      return QueueItem(
        path: path,
        title: title,
        artist: artist,
        album: album,
        durationMs: durationSec * 1000,
        coverUrl: coverUrl,
        source: source.isEmpty ? null : source,
        cloudInfoJson: ctx == null ? null : jsonEncode(ctx.toJson()),
      );
    }
    String? onlineSongJson;
    if (isOnline && pluginId.isNotEmpty) {
      onlineSongJson = jsonEncode({
        'pluginId': pluginId,
        'format': format.isEmpty ? 'lx' : format,
        'source': source,
        'musicInfo': musicInfo,
      });
    }
    return QueueItem(
      path: path,
      title: title,
      artist: artist,
      album: album,
      durationMs: durationSec * 1000,
      coverUrl: coverUrl,
      source: source.isEmpty ? null : source,
      onlineSongJson: onlineSongJson,
    );
  }
}
