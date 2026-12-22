part of 'player_provider.dart';

extension PlayerNotifierSourceSwitch on PlayerNotifier {
  Future<bool> _autoSwitchSource(QueueItem item, {required int index}) async {
    final settings = _ref.read(settingsProvider).valueOrNull;
    if ((settings?.onlineFailureBehavior ?? 'autoswitch') != 'autoswitch') {
      return false;
    }
    final now = DateTime.now();
    final lastAutoSwitchAt = _lastAutoSwitchAt;
    if (_lastAutoSwitchPath == item.path &&
        lastAutoSwitchAt != null &&
        now.difference(lastAutoSwitchAt) < const Duration(milliseconds: 800)) {
      return false;
    }
    _lastAutoSwitchAt = now;
    _lastAutoSwitchPath = item.path;

    final ctxKey = '${item.title}|${item.artist}';
    if (_switchCtxKey != ctxKey) {
      _switchCtxKey = ctxKey;
      _failedPluginIds.clear();
    }
    if (item.title.trim().isEmpty || index < 0) return false;

    final onlineSongJson = item.onlineSongJson;
    if (onlineSongJson == null || onlineSongJson.isEmpty) return false;
    Map<String, dynamic> songJson;
    try {
      songJson = decodeJsonMap(onlineSongJson);
    } catch (e) {
      AppLog.debug('play', '解析在线歌曲元数据失败: $e');
      return false;
    }
    final failedId = jsonStringOrNull(songJson['pluginId']) ?? '';
    if (failedId.isNotEmpty) _failedPluginIds.add(failedId);

    PluginEngine engine;
    List<PluginSource> sources;
    try {
      engine = await _ref.read(pluginEngineProvider.future);
      sources = await engine.store.loadSources();
    } catch (_) {
      // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
      return false;
    }
    final enabled = sources.where((s) => s.enabled).toList();
    final quality = _preferredOnlineQuality;

    if (!usesMfSandboxValue(jsonStringOrNull(songJson['format']))) {
      final sourceKey = jsonStringOrNull(songJson['source']) ?? '';
      final musicInfo = songJson['musicInfo'];
      if (sourceKey.isNotEmpty && musicInfo is Map && musicInfo.isNotEmpty) {
        for (final s in enabled) {
          if (_failedPluginIds.contains(s.id)) continue;
          if (s.format != PluginFormat.lx) continue;
          if (!s.sources.contains(sourceKey)) continue;
          try {
            final result = await engine.getMusicUrl(
              s,
              sourceKey,
              Map<String, dynamic>.from(musicInfo),
              quality,
            );
            final url = jsonStringOrNull(result?['url']);
            if (result == null || !PlayerNotifier._isPlayableUrl(url)) {
              _failedPluginIds.add(s.id);
              continue;
            }
            final newItem = item.copyWith(
              onlineSongJson: jsonEncode({...songJson, 'pluginId': s.id}),
            );
            return await _replaceAndPlay(newItem, index);
          } catch (e) {
            AppLog.debug('play', '插件 ${s.id} 换源尝试失败: $e');
            _failedPluginIds.add(s.id);
          }
        }
      }
    }

    // 源键与移动端 _onlineSourceKey 同语义：pluginId 优先，其次 lx source
    String? sourceKey;
    final pid = songJson['pluginId'];
    if (pid is String && pid.isNotEmpty) {
      sourceKey = 'plugin:$pid';
    } else {
      final src = songJson['source'];
      if (src is String && src.isNotEmpty) sourceKey = 'lx:$src';
    }
    // 上次该源重搜命中的插件置顶优先：同源后续歌曲直达命中插件；
    // 插件被移除/禁用（不在启用列表）时映射自动失效
    final learnedId = sourceKey == null
        ? null
        : _reSearchPluginForSource[sourceKey];
    if (learnedId != null) {
      final li = enabled.indexWhere((s) => s.id == learnedId);
      if (li > 0) {
        enabled.insert(0, enabled.removeAt(li));
      } else if (li < 0) {
        _reSearchPluginForSource.remove(sourceKey);
      }
    }

    final keyword = '${item.title} ${item.artist}'.trim();
    var tried = 0;
    for (final s in enabled) {
      if (_failedPluginIds.contains(s.id)) continue;
      if (tried >= 3) break;
      tried++;
      try {
        List<PluginSearchResult> hits;
        if (s.format == PluginFormat.lx) {
          final keys = s.sources.isEmpty ? <String>['default'] : s.sources;
          hits = [];
          for (final key in keys) {
            hits.addAll(
              await engine.searchInPlugin(s, key, keyword, limit: 10),
            );
          }
        } else {
          hits = await PluginCatalogService(
            engine,
            sources,
          ).searchMusic(s, keyword, limit: 10);
        }
        final pick = _pickMatch(hits, item.title, item.artist);
        if (pick == null) {
          _failedPluginIds.add(s.id);
          continue;
        }
        final newItem = PluginSearchService(
          engine,
          sources,
        ).toQueueItem(s, pick);
        if (await _replaceAndPlay(newItem, index)) {
          // 学习映射写入：remove 先刷新插入序，超限 LRU 淘汰最早条目（与移动端一致）
          final sk = sourceKey;
          if (sk != null) {
            _reSearchPluginForSource.remove(sk);
            _reSearchPluginForSource[sk] = s.id;
            if (_reSearchPluginForSource.length > 32) {
              _reSearchPluginForSource.remove(
                _reSearchPluginForSource.keys.first,
              );
            }
          }
          return true;
        }
        _failedPluginIds.add(s.id);
      } catch (_) {
        // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
        _failedPluginIds.add(s.id);
      }
    }
    return false;
  }

  Future<bool> _replaceAndPlay(QueueItem newItem, int index) async {
    if (index < 0 || index >= state.queue.length) return false;
    final queue = [...state.queue];
    queue[index] = newItem;
    state = state.copyWith(queue: queue, current: newItem);
    try {
      return await _playAt(index);
    } catch (_) {
      // 兜底：解析/降级容错，异常按兜底值继续（不阻断主流程）。
      return false;
    }
  }

  PluginSearchResult? _pickMatch(
    List<PluginSearchResult> hits,
    String title,
    String artist,
  ) {
    // 松归一单点实现在 Rust core（match_norm::loose_norm），失败回退本地实现。
    String norm(String s) {
      try {
        return looseNorm(text: s);
      } catch (_) {
        // 测试环境或 native 库未加载：本地实现
        return s.toLowerCase().replaceAll(RegExp(r'[\s（）()【】\[\]·・\-_~～]'), '');
      }
    }

    final t = norm(title);
    if (t.isEmpty) return null;
    Set<String> artistSet(String raw) => raw
        .split(RegExp(r'[/、,，&]'))
        .map(norm)
        .where((a) => a.isNotEmpty)
        .toSet();
    final artists = artistSet(artist);
    for (final h in hits) {
      if (norm(h.name) != t) continue;
      if (artists.isEmpty ||
          artistSet(h.singer).intersection(artists).isNotEmpty) {
        return h;
      }
    }
    for (final h in hits) {
      final hn = norm(h.name);
      if ((hn.contains(t) || t.contains(hn)) &&
          artistSet(h.singer).intersection(artists).isNotEmpty) {
        return h;
      }
    }
    return null;
  }
}
