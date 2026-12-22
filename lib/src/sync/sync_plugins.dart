part of 'sync_provider.dart';

extension _SyncPlugins on SyncNotifier {
  Future<void> _syncPluginsDownload() async {
    final data = await _action('plugin_sync_download', {
      'user_id': _ciyuanxiId,
    });
    // 云端删除广播裁剪：其他端删除的订阅链接先移除，避免随后合并又加回
    final deletedSubUrls =
        (jsonListOrNull(data['deleted_subscription_urls']) ?? const [])
            .whereType<String>()
            .toSet();
    if (deletedSubUrls.isNotEmpty) {
      await _ref
          .read(pluginSubscriptionsProvider.notifier)
          .removeByUrls(deletedSubUrls);
    }
    final deletedPluginIds =
        (jsonListOrNull(data['deleted_plugin_ids']) ?? const [])
            .whereType<String>()
            .toSet();
    final cloudSubs = (jsonListOrNull(data['subscriptions']) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    if (cloudSubs.isNotEmpty) {
      await _ref
          .read(pluginSubscriptionsProvider.notifier)
          .mergeFromCloud(cloudSubs);
    }
    final items = (jsonListOrNull(data['plugins']) ?? const [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList();
    final cloudIds = items
        .map((e) => (jsonStringOrNull(e['id']) ?? '').trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final prefs = await SharedPreferences.getInstance();
    final cloudInstalled =
        (prefs.getStringList(SyncNotifier._cloudPluginIdsKey) ?? []).toSet();
    // 差集（云端没有的 tracked id）+ 删除广播账本：其他端卸载的插件
    // 真删本地（账本 id 限定本地已装，避免对未装插件的无谓移除）
    final installedIds = _ref
        .read(pluginManagerProvider)
        .sources
        .map((s) => s.id)
        .toSet();
    final gonePlugins = <String>{
      ...cloudInstalled.where((id) => !cloudIds.contains(id)),
      ...deletedPluginIds.where(installedIds.contains),
    };
    if (gonePlugins.isNotEmpty) {
      final manager = _ref.read(pluginManagerProvider.notifier);
      for (final id in gonePlugins) {
        try {
          await manager.remove(id);
          cloudInstalled.remove(id);
        } catch (e) {
          AppLog.debug('sync', '清理云端已删插件失败: $e');
        }
      }
      await prefs.setStringList(
        SyncNotifier._cloudPluginIdsKey,
        cloudInstalled.toList(),
      );
    }
    if (items.isEmpty) return;
    final manager = _ref.read(pluginManagerProvider.notifier);
    final engine = await _ref.read(pluginEngineProvider.future);
    final existingIds = (await engine.store.loadSources())
        .map((s) => s.id)
        .toSet();
    final installedNow = <String>{};
    final staleCloudIds = <String>{};
    final linkFetchFailures = <String>[];
    for (final item in items) {
      final cloudId = jsonStringOrNull(item['id'])?.trim() ?? '';
      if (cloudId.isEmpty || existingIds.contains(cloudId)) continue;
      if (await PluginUpdateTombstones.contains(cloudId)) {
        // 更新换 id 的旧版本残留：不恢复，顺手从云端清掉，避免
        // 旧脚本被拉回后再次自报更新导致弹窗反复
        staleCloudIds.add(cloudId);
        continue;
      }
      var script = jsonStringOrNull(item['script']) ?? '';
      if (item['scriptEncoded'] == true && script.isNotEmpty) {
        try {
          script = SyncNotifier._decodeRevBase64(script);
        } catch (_) {
          // 解析兜底：跳过解码失败的云插件脚本
          continue;
        }
      }
      if (script.trim().isEmpty) {
        // 链接型插件（云端只存链接元数据，script 为空）：从源链接现拉
        // 脚本再安装（对齐桌面端；旧快照有脚本时不会走到这里）
        final srcUrl = (jsonStringOrNull(item['sourceUrl']) ?? '').trim();
        final filePath = (jsonStringOrNull(item['filePath']) ?? '').trim();
        final linkUrl = _isHttpUrl(srcUrl)
            ? srcUrl
            : (_isHttpUrl(filePath) ? filePath : '');
        if (linkUrl.isEmpty) continue;
        script = await fetchPluginScript(linkUrl) ?? '';
        if (script.trim().isEmpty) {
          final name = (jsonStringOrNull(item['name']) ?? '').trim();
          linkFetchFailures.add(name.isEmpty ? linkUrl : name);
          AppLog.warn('sync', '链接型插件 "$name" 源链接拉取失败: $linkUrl');
          continue;
        }
      }
      try {
        final source = await manager.installFromScript(
          script,
          nameOverride:
              jsonStringOrNull(item['name'])?.trim().isNotEmpty == true
              ? jsonString(item['name'])
              : null,
          versionOverride:
              jsonStringOrNull(item['version'])?.trim().isNotEmpty == true
              ? jsonString(item['version'])
              : null,
          sourceUrl: jsonStringOrNull(item['sourceUrl'])?.trim() ?? '',
        );
        if (item['enabled'] == false && source.enabled) {
          await manager.toggleEnabled(source.id);
        }
        // 用户变量解密恢复（与桌面/移动同步协议一致）
        final encBlock = item['userVariablesEncrypted'];
        if (encBlock is Map) {
          final ciyuanxiId = _ciyuanxiId;
          if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
            final values = PluginUserVarCrypto.decrypt(
              ciyuanxiId,
              encBlock.cast<String, dynamic>(),
            );
            if (values != null && values.isNotEmpty) {
              await _ref
                  .read(pluginUserVarValuesProvider.notifier)
                  .save(source.id, values);
            }
          }
        }
        installedNow.add(source.id);
      } catch (e) {
        AppLog.warn('sync', '安装云同步插件失败: $e');
      }
    }
    if (installedNow.isNotEmpty) {
      final all = {...cloudInstalled, ...installedNow}.toList();
      await prefs.setStringList(SyncNotifier._cloudPluginIdsKey, all);
    }
    if (staleCloudIds.isNotEmpty) {
      final ciyuanxiId = _ciyuanxiId;
      if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
        try {
          await _action('plugin_sync_delete', {
            'user_id': ciyuanxiId,
            'plugin_ids': staleCloudIds.toList(),
          });
        } catch (e) {
          AppLog.debug('sync', '清理云端旧版本插件失败: $e');
        }
      }
    }
    if (linkFetchFailures.isNotEmpty) {
      // 链接型插件源拉取失败：明确报错（不中断其他同步步骤，由
      // _runSteps 汇总为「部分完成」提示）
      throw Exception(
        tr('链接型插件 {names} 源链接拉取失败（源可能已失效）', {
          'names': linkFetchFailures.join('、'),
        }),
      );
    }
  }

  Future<void> _syncPluginsUpload() async {
    final engine = await _ref.read(pluginEngineProvider.future);
    final sources = await engine.store.loadSources();
    final dir = await _ref.read(appDataDirProvider.future);
    final subs = _ref
        .read(pluginSubscriptionsProvider)
        .map((s) => s.toJson())
        .toList();
    if (sources.isEmpty) {
      if (subs.isEmpty) return;
      await _action('plugin_sync_upload_one', {
        'user_id': _ciyuanxiId,
        'plugin': <String, dynamic>{},
        'is_first': true,
        'subscriptions': subs,
      });
      return;
    }
    var first = true;
    for (final p in sources) {
      try {
        final scriptPath = '$dir/plugins/${p.id}.js';
        // 链接型插件（导入来源为 http(s) URL）只同步链接元数据，script
        // 留空不传本体（对齐桌面端）；仅本地文件导入的插件同步脚本本体
        final isLinkOnly = _isHttpUrl(p.sourceUrl) || _isHttpUrl(p.filePath);
        var script = '';
        if (!isLinkOnly) {
          script = await rust.readPluginFile(path: scriptPath);
          if (script.trim().isEmpty) continue;
        }
        final plugin = <String, dynamic>{
          'id': p.id,
          'name': p.name,
          'version': p.version,
          'author': p.author,
          'description': p.description,
          'enabled': p.enabled,
          'sources': p.sources,
          'filePath': scriptPath,
          'sourceUrl': p.sourceUrl,
          'sortOrder': p.sortOrder,
          'script': isLinkOnly ? '' : SyncNotifier._encodeRevBase64(script),
          'scriptEncoded': !isLinkOnly,
        };
        // 用户变量加密上传（与桌面/移动同步协议一致）
        final ciyuanxiId = _ciyuanxiId;
        if (ciyuanxiId != null && ciyuanxiId.isNotEmpty) {
          final userVars = await _ref
              .read(pluginUserVarValuesProvider.notifier)
              .valuesOf(p.id);
          if (userVars.isNotEmpty) {
            final block = PluginUserVarCrypto.encrypt(ciyuanxiId, userVars);
            if (block != null) plugin['userVariablesEncrypted'] = block;
          }
        }
        await _action('plugin_sync_upload_one', {
          'user_id': _ciyuanxiId,
          'plugin': plugin,
          'is_first': first,
          'subscriptions': subs,
        });
        first = false;
      } catch (e) {
        AppLog.warn('sync', '上传插件到云端失败: $e');
      }
    }
  }
}
