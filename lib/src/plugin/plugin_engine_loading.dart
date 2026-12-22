part of 'plugin_engine.dart';

extension PluginEngineLoading on PluginEngine {
  // ==================== 脚本格式检测 / 头信息解析 ====================

  bool isLxPluginScript(String script) {
    final trimmed = script.trim();

    final hasMusicFreeExport =
        RegExp(r'\bmodule\.exports\s*[.=]').hasMatch(trimmed) ||
        RegExp(r'\bexports\s*\.\s*default\s*=').hasMatch(trimmed);
    final hasMusicFreePlatform = RegExp(
      r"""\bplatform\s*[=:]\s*['"]""",
    ).hasMatch(trimmed);
    final hasMusicFreeSearch = RegExp(
      r'''\bsearch\s*[=:]\s*function|\.search\s*=\s*(async\s+)?\(''',
    ).hasMatch(trimmed);

    if (hasMusicFreeExport || (hasMusicFreePlatform && hasMusicFreeSearch)) {
      return false;
    }

    // 服务端下发规则优先（ensureFormatRules 缓存），未拉到/为空回退内置
    final lxPatterns = PluginEngine._formatRules?['lxPatterns'];
    if (lxPatterns is List && lxPatterns.isNotEmpty) {
      for (final entry in lxPatterns) {
        if (entry is! Map) continue;
        final pattern = entry['pattern']?.toString() ?? '';
        if (pattern.isEmpty) continue;
        if (!RegExp(pattern).hasMatch(trimmed)) continue;
        final require = entry['require']?.toString() ?? '';
        if (require.isNotEmpty && !RegExp(require).hasMatch(trimmed)) {
          continue;
        }
        return true;
      }
      return false;
    }

    if (RegExp(r'\blx\s*\.\s*(on|send)\s*\(').hasMatch(trimmed)) return true;
    if (RegExp(r'EVENT_NAMES\s*\.\s*request').hasMatch(trimmed)) return true;
    if (RegExp(r"""globalThis\s*\[\s*['"]lx['"]\s*]""").hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'globalThis\s*\.\s*lx\b').hasMatch(trimmed)) return true;
    if (RegExp(r'globalThis').hasMatch(trimmed) &&
        RegExp(r'\bEVENT_NAMES\b').hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'SERVER_SCRIPT_CONFIG').hasMatch(trimmed)) return true;
    if (RegExp(
      r'\\u0053\\u0043\\u0052\\u0049\\u0050\\u0054\\u005f\\u004d\\u0044\\u0035',
    ).hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'\\u006c\\u0078').hasMatch(trimmed) &&
        RegExp(
          r'\\u0067\\u006c\\u006f\\u0062\\u0061\\u006c\\u0054\\u0068\\u0069\\u0073',
        ).hasMatch(trimmed)) {
      return true;
    }
    // 新一代 VM 加壳混淆插件（如 ikun 等加密音源）：脚本体被 VM 字节码
    // 完全隐藏，但头部保留明文模板常量 SCRIPT_MD5 / MUSIC_QUALITY
    if (RegExp(r'SCRIPT_MD5|MUSIC_QUALITY\s*=').hasMatch(trimmed)) {
      return true;
    }
    return false;
  }

  /// animemusic/1 格式识别（meta + call 统一入口）
  bool isAnimePluginScript(String script) =>
      RegExp(r"""["']animemusic\/1["']""").hasMatch(script);

  /// Baka V2 插件：首行精确等于标记（服务端下发 bakaV2Marker 优先，
  /// 默认 `// @baka-provider 2`，允许 BOM/\r）
  bool isBakaV2PluginScript(String script) {
    final body = script.startsWith('\uFEFF') ? script.substring(1) : script;
    final nl = body.indexOf('\n');
    final first = nl < 0 ? body : body.substring(0, nl);
    final marker =
        jsonStringOrNull(PluginEngine._formatRules?['bakaV2Marker'])?.trim() ??
        '';
    final effective = marker.isNotEmpty ? marker : '// @baka-provider 2';
    return first.replaceAll('\r', '') == effective;
  }

  Map<String, String> parseLxScriptInfo(String script) {
    final match = RegExp(r'^/\*[\S|\s]+?\*/').firstMatch(script);
    final result = <String, String>{};
    if (match == null) return result;
    final header = match.group(0)!;
    final rxp = RegExp(r'^\s?\*\s?@(\w+)\s(.+)$');
    for (final line in header.split(RegExp(r'\r?\n'))) {
      final m = rxp.firstMatch(line);
      if (m == null) continue;
      result[m.group(1)!] = m.group(2)!.trim();
    }
    return result;
  }

  // ==================== 加载 ====================

  Future<Map<String, dynamic>?> loadLx(
    String pluginId,
    String script, {
    Map<String, String>? scriptInfo,
  }) async {
    final bytes = utf8.encode(script);
    if (bytes.length > PluginEngine._maxPluginSize) {
      throw PluginEngineException(tr('插件大小超过 2MB'));
    }
    if (script.trim().isEmpty) {
      throw PluginEngineException(tr('插件内容为空'));
    }

    final result = EngineLoadResult.fromJsonString(
      await frb.pluginEngineLoadLx(
        dataDir: dataDir,
        pluginId: pluginId,
        script: script,
        scriptInfoJson: jsonEncode(scriptInfo ?? {}),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      _ready.remove(pluginId);
      throw PluginEngineException(result.error ?? tr('LX 插件初始化失败'));
    }
    _ready.add(pluginId);
    _metadata[pluginId] = result.metadata ?? {};
    return result.metadata;
  }

  Future<Map<String, dynamic>?> loadMusicFree(
    String pluginId,
    String script, {
    Map<String, String>? userVars,
  }) async {
    final bytes = utf8.encode(script);
    if (bytes.length > PluginEngine._maxPluginSize) {
      throw PluginEngineException(tr('插件大小超过 2MB'));
    }
    if (script.trim().isEmpty) {
      throw PluginEngineException(tr('插件内容为空'));
    }

    final result = EngineLoadResult.fromJsonString(
      await frb.pluginEngineLoadMusicfree(
        dataDir: dataDir,
        pluginId: pluginId,
        script: script,
        userVarsJson: jsonEncode(userVars ?? {}),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      _ready.remove(pluginId);
      throw PluginEngineException(result.error ?? tr('插件加载失败'));
    }
    _ready.add(pluginId);
    _metadata[pluginId] = result.metadata ?? {};
    return result.metadata;
  }

  Future<dynamic> call(
    String pluginId,
    String method,
    List<dynamic> args, {
    int timeoutMs = PluginEngine._requestTimeout,
    Map<String, String>? userVars,
  }) async {
    final sandboxId = _resolveId(pluginId);
    if (!_ready.contains(sandboxId)) {
      throw PluginEngineException(
        tr('插件实例不存在: {pluginId}', {'pluginId': pluginId}),
      );
    }
    if (method == 'request' && PluginEngine.isAuthBanned(sandboxId)) {
      final until = _PluginAuthCircuit._authBannedUntil[sandboxId];
      throw PluginEngineException(
        tr('音源鉴权失效已临时熔断（{wait}后自动重试）: {pluginId}', {
          'wait': until == null
              ? '稍后'
              : _PluginAuthCircuit._banWaitLabel(until),
          'pluginId': sandboxId,
        }),
      );
    }
    final result = EngineCallResult.fromJsonString(
      await frb.pluginEngineCall(
        dataDir: dataDir,
        pluginId: sandboxId,
        method: method,
        argsJson: jsonEncode(_toCloneableArgs(args)),
        userVarsJson: userVars == null ? null : jsonEncode(userVars),
        timeoutMs: BigInt.from(timeoutMs),
      ),
    );
    _emitLogs(result.logs);
    _emitLxUpdateAlerts(result.lxUpdateAlerts);
    if (!result.ok) {
      final err = result.error ?? tr('方法调用失败');
      if (method == 'request' && PluginEngine.isAuthFailureMessage(err)) {
        _PluginAuthCircuit._markAuthFailure(sandboxId, err);
      }
      throw PluginEngineException(err);
    }
    if (method == 'request') _PluginAuthCircuit._authFailStreak[sandboxId] = 0;
    return result.data;
  }

  Future<Map<String, dynamic>?> ensureLoaded(PluginSource source) async {
    if (!source.enabled) return null;
    final id = _resolveId(source.id);
    if (_ready.contains(id)) return _metadata[id];

    final existing = _ensureLock[source.id];
    if (existing != null) return existing;

    final future = _doEnsureLoaded(source);
    _ensureLock[source.id] = future;
    try {
      return await future;
    } finally {
      unawaited(_ensureLock.remove(source.id));
    }
  }

  Future<Map<String, dynamic>?> _doEnsureLoaded(PluginSource source) async {
    try {
      final script = await store.readScript(source.id);
      if (script == null || script.isEmpty) {
        AppLog.warn('plugin', '${source.name}(${source.id}) 脚本为空或不存在');
        return null;
      }
      final isLx = source.format == PluginFormat.lx;
      final info = isLx
          ? await loadLx(
              source.id,
              script,
              scriptInfo: parseLxScriptInfo(script),
            )
          : await loadMusicFree(
              source.id,
              script,
              userVars: await userVarsProvider?.call(source.id),
            );
      if (info != null) {
        AppLog.info(
          'plugin',
          '${source.name}(${source.id}) 加载成功 (${source.format.value})',
        );
      }
      if (info != null && info['id'] != null && info['id'] != source.id) {
        final newId = info['id'].toString();
        if (_ready.contains(newId)) {
          linkAlias(source.id, newId);
        }
      }
      return info;
    } catch (e) {
      AppLog.error('plugin', '${source.name}(${source.id}) 加载失败: $e');
      return null;
    }
  }

  // ==================== 可播放能力 ====================

  Future<bool> canPlayMusic(PluginSource source) async {
    if (!source.enabled) return false;
    try {
      final meta = await ensureLoaded(source);
      if (meta == null) return false;
      if (source.format.usesMfSandbox) {
        final methods = meta['_availableMethods'];
        return methods is List && methods.contains('getMediaSource');
      }
      final sources = meta['sources'];
      if (sources is! Map) return false;
      for (final v in sources.values) {
        if (v is! Map) continue;
        if (v['type'] is String && v['type'] != 'music') continue;
        final actions = v['actions'];
        if (actions is List && actions.contains('musicUrl')) return true;
      }
      return false;
    } catch (_) {
      // 解析兜底：元数据结构异常时按不可播放处理
      return false;
    }
  }
}
