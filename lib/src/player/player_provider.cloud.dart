part of 'player_provider.dart';

// 网盘曲目播放接入（与移动端 player_provider.cloud.dart 同构）。
//
// QueueItem.path = cloud://<provider>/<accountId>/<urlEncodedFileJson>，
// 是唯一标识兼直链缓存键；cloudInfoJson 为结构化上下文（CloudPlayContext），
// 会话恢复/跨页传递不依赖 path 反解。直链失效（起播失败）清缓存重取一次，
// 重试仍失败按普通播放失败处理，不触发插件换源。

/// 网盘播放上下文：QueueItem.cloudInfoJson 的载荷。
class CloudPlayContext {
  const CloudPlayContext({
    required this.provider,
    required this.accountId,
    required this.file,
    this.share,
  });

  /// 网盘注册 id（cloud_registry）。
  final String provider;

  /// 绑定账号 id；分享免登录直链（无需凭据的盘）传 '_'。
  final String accountId;

  final CloudFile file;

  /// 分享上下文：免转存直链（directPlayable）播放时携带。
  final CloudShareParse? share;

  /// 播放标识：`cloud://<provider>/<accountId>/<urlEncodedFileJson>`。
  String get path =>
      'cloud://$provider/$accountId/${Uri.encodeComponent(jsonEncode(file.toJson()))}';

  Map<String, dynamic> toJson() {
    final share = this.share;
    return {
      'provider': provider,
      'accountId': accountId,
      'file': file.toJson(),
      if (share != null)
        'share': {
          'providerId': share.providerId,
          'shareId': share.shareId,
          'shareToken': share.shareToken,
          'passcode': share.passcode,
          'directPlayable': share.directPlayable,
          'files': share.files.map((f) => f.toJson()).toList(),
        },
    };
  }

  static CloudPlayContext? tryParse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final j = decodeJsonMap(raw);
      final shareJson = j['share'];
      return CloudPlayContext(
        provider: (j['provider'] ?? '').toString(),
        accountId: (j['accountId'] ?? '').toString(),
        file: CloudFile.fromJson(
          asJsonMapOrNull(j['file']) ?? const <String, dynamic>{},
        ),
        share: shareJson is Map<String, dynamic>
            ? CloudShareParse(
                providerId: (shareJson['providerId'] ?? '').toString(),
                shareId: shareJson['shareId']?.toString(),
                shareToken: shareJson['shareToken']?.toString(),
                passcode: shareJson['passcode']?.toString(),
                directPlayable: shareJson['directPlayable'] == true,
                files:
                    jsonListOrNull(shareJson['files'])
                        ?.whereType<Map<String, dynamic>>()
                        .map(CloudFile.fromJson)
                        .toList() ??
                    const <CloudFile>[],
              )
            : null,
      );
    } catch (e) {
      AppLog.warn('cloud', '网盘播放上下文解析失败: $e');
      return null;
    }
  }

  /// 仅凭 cloud:// path 反解上下文（歌单条目等只存 path 的场景，与移动端
  /// 同构）；分享上下文（share）无法从 path 恢复，恒为 null。
  static CloudPlayContext? fromPath(String path) {
    if (!path.startsWith('cloud://')) return null;
    final rest = path.substring('cloud://'.length);
    final p1 = rest.indexOf('/');
    if (p1 <= 0) return null;
    final p2 = rest.indexOf('/', p1 + 1);
    if (p2 <= 0) return null;
    try {
      return CloudPlayContext(
        provider: rest.substring(0, p1),
        accountId: rest.substring(p1 + 1, p2),
        file: CloudFile.fromJson(
          decodeJsonMap(Uri.decodeComponent(rest.substring(p2 + 1))),
        ),
      );
    } catch (e) {
      AppLog.debug('cloud', '解析网盘播放上下文失败: $e');
      return null;
    }
  }
}

/// 网盘浏览页/链接导入页构造可播放队列条目（时长由播放器实测回填）。
QueueItem cloudPlayQueueItem(
  CloudPlayContext ctx, {
  String? title,
  String? artist,
  String? coverUrl,
}) => QueueItem(
  path: ctx.path,
  title: title ?? ctx.file.name,
  artist: artist ?? '',
  album: '',
  coverUrl: coverUrl,
  source: 'cloud:${ctx.provider}',
  cloudInfoJson: jsonEncode(ctx.toJson()),
);

extension PlayerNotifierCloud on PlayerNotifier {
  /// 网盘曲目播放：直链缓存 → getDirectLink/getShareDirectLink → 在线管线。
  Future<void> _playCloud(QueueItem item, int epoch) async {
    final ctx = CloudPlayContext.tryParse(item.cloudInfoJson);
    if (ctx == null) throw StateError(tr('网盘歌曲信息缺失，请重新添加'));
    final provider = cloudProviderById(ctx.provider);
    if (provider == null) throw StateError(tr('该网盘暂未支持'));

    // 凭据：先按绑定的 accountId 精确取，再退该盘单账号便捷读取
    var cred = ctx.accountId == '_' || ctx.accountId.isEmpty
        ? null
        : await CloudCredentialsStore.instance.credFor(
            provider.id,
            ctx.accountId,
          );
    if (epoch != _playEpoch) return;
    cred ??= await CloudCredentialsStore.instance.soleCredFor(provider.id);
    if (epoch != _playEpoch) return;

    final share = ctx.share;
    final fromShare = share != null && share.directPlayable;
    if (cred == null && !fromShare) {
      throw StateError(tr('网盘账号未绑定或已失效'));
    }

    Future<CloudDirectLink> resolve() => share != null && share.directPlayable
        ? provider.getShareDirectLink(cred, share, ctx.file)
        : provider.getDirectLink(cred ?? const <String, String>{}, ctx.file);

    final key = item.path;
    var link = await DirectLinkCache.instance.get(key, provider.directLinkTtl);
    if (epoch != _playEpoch) return;
    if (link == null) {
      link = await resolve();
      if (epoch != _playEpoch) return;
      DirectLinkCache.instance.put(key, link);
    }

    try {
      await _startCloudUrl(link.url, headers: link.headers, epoch: epoch);
    } catch (e) {
      if (epoch != _playEpoch) return;
      // 直链可能已过期：清缓存重取一次；仍失败交上层按播放失败处理
      AppLog.warn('cloud', '网盘直链起播失败，重取一次: $e');
      DirectLinkCache.instance.invalidate(key);
      final fresh = await resolve();
      if (epoch != _playEpoch) return;
      DirectLinkCache.instance.put(key, fresh);
      await _startCloudUrl(fresh.url, headers: fresh.headers, epoch: epoch);
    }
  }

  /// 网盘直链起播（腕上端在线管线子集）：清洗 URL + 请求头归一 → 流缓存
  /// 伺服或 setUrl。网盘直链均为明文流，无 ekey/cek 分支、无 DSP 管线。
  Future<void> _startCloudUrl(
    String url, {
    Map<String, String>? headers,
    required int epoch,
  }) async {
    if (epoch != _playEpoch) return;
    final cleaned = sanitizeMediaUrl(url);
    if (cleaned.isEmpty) throw StateError(tr('无效的播放链接'));
    final h = normalizeMediaRequestHeaders(cleaned, headers);
    _currentMediaUrl = cleaned;
    _currentHeaders = h;
    _usedCacheSource = false;
    StreamCache.instance.budgetMB =
        _ref.read(settingsProvider).valueOrNull?.streamCacheSizeMB ?? 200;
    unawaited(StreamCache.instance.settle());
    final cacheSource = await StreamCache.instance.sourceFor(
      cleaned,
      headers: h,
    );
    if (epoch != _playEpoch) return;
    if (cacheSource != null) {
      try {
        await _player.setAudioSource(cacheSource);
        _usedCacheSource = true;
        return;
      } catch (e) {
        AppLog.debug('cache', '清理失效网盘流缓存失败: $e');
        await StreamCache.instance.evict(cleaned);
      }
    }
    if (epoch != _playEpoch) return;
    await _player.setUrl(cleaned, headers: h);
  }
}
