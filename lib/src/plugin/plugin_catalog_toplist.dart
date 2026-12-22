part of 'plugin_catalog.dart';

extension PluginCatalogToplist on PluginCatalogService {
  Future<Set<String>> _availableMethods(PluginSource source) async {
    await engine.ensureLoaded(source);
    final meta = engine.metadataOf(source.id);
    final list = meta?['_availableMethods'];
    if (list is List) return list.map((e) => e.toString()).toSet();
    return const {};
  }

  Future<bool> supportsTopLists(PluginSource source) async {
    if (source.format == PluginFormat.lx) {
      return lxToplistSources.contains(source);
    }
    return (await _availableMethods(source)).contains('getTopLists');
  }

  // ==================== 基础调用 ====================

  Future<dynamic> _call(
    PluginSource source,
    String method,
    List<dynamic> args, {
    int timeoutMs = 30000,
  }) async {
    await engine.ensureLoaded(source);
    return engine.call(source.id, method, args, timeoutMs: timeoutMs);
  }

  // ==================== 榜单 ====================

  Future<List<MfSheetItem>> getTopLists(PluginSource source) async {
    if (source.format == PluginFormat.lx) return _getLxTopLists(source);
    try {
      final result = await _call(source, 'getTopLists', []);
      if (result is! List) return const [];
      final items = <MfSheetItem>[];
      for (final category in result) {
        if (category is! Map) continue;
        final cat = category.cast<String, dynamic>();
        final data = cat['data'];
        if (data is List && data.isNotEmpty) {
          for (final e in data) {
            if (e is! Map) continue;
            final m = Map<String, dynamic>.from(e);
            m['_isTopList'] = true;
            items.add(_toSheet(m, source, categoryTitle: cat['title']));
          }
        } else {
          cat['_isTopList'] = true;
          items.add(_toSheet(cat, source));
        }
      }
      return items;
    } catch (e) {
      AppLog.warn('plugin', '[toplist] ${source.name} 获取榜单失败: $e');
      return const [];
    }
  }

  /// LX 音源榜单：走 lx_toplist 兜底模块（服务端下发 JS 优先、Rust builtin 兜底），
  /// 各平台分组扁平进单组。榜单 description 写入 MfSheetItem.artist 使 subtitle
  /// 可显示榜单描述；分组标题在榜单页无独立展示位，故不传 categoryTitle。
  Future<List<MfSheetItem>> _getLxTopLists(PluginSource source) async {
    final keys = source.sources
        .where((k) => const {'wy', 'kg', 'kw', 'tx'}.contains(k))
        .toList();
    final groups = await lxToplistBoardsFallback(keys);
    final items = <MfSheetItem>[];
    for (final category in groups) {
      if (category is! Map) continue;
      final cat = category.cast<String, dynamic>();
      final data = cat['data'];
      if (data is! List) continue;
      for (final e in data) {
        if (e is! Map) continue;
        final m = Map<String, dynamic>.from(e);
        m['_isTopList'] = true;
        m['_lxSource'] = (m['source'] ?? '').toString();
        final desc = (m['description'] ?? '').toString();
        if (desc.isNotEmpty) m['artist'] = desc;
        items.add(_toSheet(m, source));
      }
    }
    return items;
  }

  Future<List<PluginSearchResult>> getTopListDetail(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    // LX 音源：走 lx_toplist 兜底模块（_lxSource 由 getTopLists 写入 raw）
    final lxKey = item['_lxSource'];
    if (lxKey is String && lxKey.isNotEmpty) {
      final boardId = (item['id'] ?? '').toString();
      final songs = await lxToplistBoardSongsFallback(
        lxKey,
        boardId,
        page: page,
      );
      return songs.map((m) => lxSearchItemToResult(lxKey, m)).toList();
    }
    final list = await _tryCallList(source, 'getTopListDetail', [item, page]);
    return _maybeFillQqDurations(source, list);
  }

  /// 回填榜单真实封面：同 coverUrl 复用 ≥3 次视为插件静态图标（榜单 API 无封面），
  /// 取该榜单第一页首个视频封面替代。单次最多 12 条控制成本，持久缓存 7 天；
  /// 拉取失败保持原图。仅 MF 源（LX 榜单封面来自真实数据）。调用方应先展示
  /// 原列表、后台调用本方法后再刷新，避免阻塞首屏
  Future<List<MfSheetItem>> enrichTopListCovers(
    PluginSource source,
    List<MfSheetItem> boards,
  ) async {
    if (boards.isEmpty || source.format == PluginFormat.lx) return boards;
    final counts = <String, int>{};
    for (final b in boards) {
      final c = b.coverUrl;
      if (c != null && c.isNotEmpty) counts[c] = (counts[c] ?? 0) + 1;
    }
    final generic = counts.entries
        .where((e) => e.value >= 3)
        .map((e) => e.key)
        .toSet();
    if (generic.isEmpty) return boards;

    final cache = await _loadTopListCoverCache();
    final now = DateTime.now().millisecondsSinceEpoch;
    final targets = <MfSheetItem>[];
    for (final b in boards) {
      if (targets.length >= _topListCoverFetchCap) break;
      final c = b.coverUrl;
      if (c != null && generic.contains(c)) targets.add(b);
    }
    if (targets.isEmpty) return boards;

    final resolved = <MfSheetItem, String>{};
    await Future.wait(
      targets.map((b) async {
        final key = '${source.id}|${b.id}';
        final hit = cache[key];
        if (hit != null &&
            now - (jsonNumOrNull(hit['ts'])?.toInt() ?? 0) <
                _topListCoverTtlMs) {
          final c = jsonStringOrNull(hit['cover']);
          if (c != null && c.isNotEmpty) resolved[b] = c;
          return;
        }
        final inflight = _topListCoverInflight[key];
        final task = inflight ?? _fetchTopListFirstCover(source, b.raw);
        _topListCoverInflight[key] = task;
        try {
          final cover = await task;
          if (cover != null && cover.isNotEmpty) {
            resolved[b] = cover;
            cache[key] = {'cover': cover, 'ts': now};
          }
        } catch (_) {
          // 拉取失败保持静态图标，不缓存失败结果
        } finally {
          if (identical(_topListCoverInflight[key], task)) {
            unawaited(_topListCoverInflight.remove(key));
          }
        }
      }),
    );
    if (resolved.isEmpty) return boards;
    await _saveTopListCoverCache(cache);
    return boards.map((b) {
      final cover = resolved[b];
      if (cover == null) return b;
      return MfSheetItem(
        id: b.id,
        title: b.title,
        artist: b.artist,
        coverUrl: cover,
        playCount: b.playCount,
        trackCount: b.trackCount,
        platform: b.platform,
        pluginId: b.pluginId,
        isTopList: b.isTopList,
        isAlbum: b.isAlbum,
        raw: b.raw,
      );
    }).toList();
  }

  Future<String?> _fetchTopListFirstCover(
    PluginSource source,
    Map<String, dynamic> item,
  ) async {
    final tracks = await getTopListDetail(source, item);
    for (final t in tracks) {
      final c = t.img;
      if (c != null && c.trim().isNotEmpty) return c;
    }
    return null;
  }

  // ==================== 歌单 ====================

  Future<List<PluginSearchResult>> getMusicSheetInfo(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final r = await getMusicSheetInfoWithEnd(source, item, page: page);
    return r.songs;
  }

  Future<({List<PluginSearchResult> songs, bool? isEnd})>
  getMusicSheetInfoWithEnd(
    PluginSource source,
    Map<String, dynamic> item, {
    int page = 1,
  }) async {
    final imported = _importedTracksOf(item);
    if (imported != null) {
      final songs = page == 1
          ? imported
                .map((e) => mfItemToSearchResult(e, source))
                .where((r) => r.name.isNotEmpty)
                .toList()
          : const <PluginSearchResult>[];
      return (songs: await _maybeFillQqDurations(source, songs), isEnd: true);
    }
    final methods = await _availableMethods(source);
    if (methods.contains('getMusicSheetInfo')) {
      final Object? raw = await _tryCallRaw(source, 'getMusicSheetInfo', [
        item,
        page,
      ]);
      if (raw != null) {
        final list = extractMfResultList(raw);
        if (list.isNotEmpty) {
          // MusicFree 宿主协议：插件把 trackIds 放在 result.sheetItem 里回传
          // （如网易云插件用模块级缓存 + sheetItem._trackIds 续页）。原样合并回
          // item（与调用方共享同一引用），下一页调用时插件可直接拿到全量 ID，
          // 不依赖其模块缓存在沙箱里存活。
          final resultSheet = raw is Map ? raw['sheetItem'] : null;
          if (resultSheet is Map) {
            try {
              item.addAll(Map<String, dynamic>.from(resultSheet));
            } catch (_) {
              // 只读 map 忽略
            }
          }
          if (page == 1) {
            // 插件歌单详情单页截断时用宿主全量补齐（酷狗 31 / QQ 50 场景）
            final fullSheet = await _hostFullSheetIfTruncated(
              source,
              item,
              list,
              extractMfIsEnd(raw),
            );
            if (fullSheet != null && fullSheet.isNotEmpty) {
              return (
                songs: await _maybeFillQqDurations(source, fullSheet),
                isEnd: true,
              );
            }
          }
          final songs = list
              .map((e) => mfItemToSearchResult(e, source))
              .where((r) => r.name.isNotEmpty)
              .toList();
          return (
            songs: await _maybeFillQqDurations(source, songs),
            isEnd: extractMfIsEnd(raw),
          );
        }
      }
    }
    if (page == 1 && methods.contains('search')) {
      final title = _stripHtml(item['title'] ?? item['name'] ?? '');
      if (title.isNotEmpty) {
        final songs = await _tryCallList(source, 'search', [title, 1, 'music']);
        return (songs: songs, isEnd: true);
      }
    }
    return (songs: const <PluginSearchResult>[], isEnd: true);
  }
}
