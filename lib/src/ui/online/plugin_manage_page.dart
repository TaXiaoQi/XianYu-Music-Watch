import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/auth_provider.dart';
import '../../cloud/cloud_credentials_store.dart';
import '../../cloud/cloud_registry.dart';
import '../../core/watch_fit.dart';
import '../../i18n/i18n.dart';
import '../../plugin/cloud_source_prefs.dart';
import '../../plugin/plugin_models.dart';
import '../../plugin/plugin_provider.dart';
import '../../plugin/plugin_subscriptions.dart';
import '../../plugin/plugin_updates.dart';
import '../common/full_dialog.dart';
import '../common/press_scale.dart';
import '../common/source_tag.dart';
import '../common/stepped_list.dart';
import '../common/theme_colors.dart';

class PluginManagePage extends ConsumerStatefulWidget {
  const PluginManagePage({super.key});

  @override
  ConsumerState<PluginManagePage> createState() => _PluginManagePageState();
}

class _PluginManagePageState extends ConsumerState<PluginManagePage> {
  bool _checking = false;
  bool _installing = false;
  // 安装中页面返回 = 取消导入（终止后台安装并静默收尾）
  bool _installCancelled = false;
  final Set<String> _updating = {};

  // 网盘伪音源行：每个已绑定网盘一条（开关/删除=解绑），腕上无排序 UI
  Map<String, int> _cloudAccountCounts = {};
  Set<String> _cloudDisabled = {};
  late final void Function() _cloudListenerReg = _onCloudStoreChanged;
  late final CloudCredentialsStore _store;

  @override
  void initState() {
    super.initState();
    _store = ref.read(cloudCredentialsStoreProvider);
    _store.addListener(_cloudListenerReg);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadCloudState());
    });
  }

  @override
  void dispose() {
    _store.removeListener(_cloudListenerReg);
    super.dispose();
  }

  void _onCloudStoreChanged() {
    if (mounted) unawaited(_loadCloudState());
  }

  Future<void> _loadCloudState() async {
    final counts = <String, int>{};
    for (final p in cloudProviders) {
      try {
        counts[p.id] = (await _store.accountsFor(p.id)).length;
      } catch (_) {
        counts[p.id] = 0; // 单盘查询失败不影响其余
      }
    }
    final disabled = await CloudSourcePrefs.getDisabled();
    if (!mounted) return;
    setState(() {
      _cloudAccountCounts = counts;
      _cloudDisabled = disabled;
    });
  }

  Future<void> _toggleCloudSource(String providerId) async {
    final cur = _cloudDisabled.contains(providerId);
    await CloudSourcePrefs.setDisabled(providerId, !cur);
    if (!mounted) return;
    setState(() {
      if (!cur) {
        _cloudDisabled.add(providerId);
      } else {
        _cloudDisabled.remove(providerId);
      }
    });
  }

  /// 删除网盘音源（整页弹窗确认）：确认后解绑该盘全部账号
  Future<void> _removeCloudSource(String providerId) async {
    final rawName = cloudProviders
        .where((p) => p.id == providerId)
        .map((p) => p.displayName)
        .firstOrNull;
    final name = rawName == null ? providerId : tr(rawName);
    final count = _cloudAccountCounts[providerId] ?? 0;
    final ok = await showFullConfirm(
      context,
      title: tr('删除网盘音源「{name}」', {'name': name}),
      message: tr('将同时解绑其下 {n} 个已绑定的网盘账号，绑定信息将无法恢复。', {'n': count}),
      okLabel: tr('删除'),
    );
    if (ok != true || !mounted) return;
    try {
      final accounts = await _store.accountsFor(providerId);
      for (final account in accounts) {
        await _store.removeAccount(providerId, account.accountId);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr('已删除「{name}」音源并解绑 {n} 个账号', {
              'name': name,
              'n': accounts.length,
            }),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('删除失败：{e}', {'e': localizeError(e)})),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  Future<PluginUpdateService> _updateService() async {
    final engine = await ref.read(pluginEngineProvider.future);
    return PluginUpdateService(
      engine,
      ref.read(pluginManagerProvider.notifier),
      subscriptionsReader: () => ref.read(pluginSubscriptionsProvider),
      serverAction: (action, body) =>
          ref.read(authProvider.notifier).requestAction(action, body),
    );
  }

  Future<void> _checkAllUpdates() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final service = await _updateService();
      final manager = ref.read(pluginManagerProvider.notifier);
      final sources = ref.read(pluginManagerProvider).sources;
      final results = await service.checkAll();
      if (!mounted) return;
      for (final s in sources) {
        final r = results[s.id];
        await manager.setUpdateAvailable(s.id, r?.hasUpdate ?? false);
      }
      final count = results.values.where((r) => r.hasUpdate).length;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? tr('发现 {count} 个插件可更新', {'count': count})
                : tr('所有插件均为最新版本'),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
      setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('检查更新失败：{e}', {'e': localizeError(e)})),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _updateOne(PluginSource s) async {
    if (_updating.contains(s.id)) return;
    setState(() => _updating.add(s.id));
    try {
      final service = await _updateService();
      final r = await service.checkPluginUpdate(s);
      if (r == null || !r.hasUpdate) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('已经是最新版本')),
            duration: const Duration(seconds: 1),
          ),
        );
        await ref
            .read(pluginManagerProvider.notifier)
            .setUpdateAvailable(s.id, false);
        return;
      }
      final outcome = await service.performPluginUpdate(s, r);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(localizeMessage(outcome.message)),
          duration: const Duration(seconds: 2),
        ),
      );
      setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('更新失败：{e}', {'e': localizeError(e)})),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updating.remove(s.id));
    }
  }

  /// 删除插件（整页弹窗确认）：与网盘音源删除保持一致的二次确认，
  /// 避免手表小屏误触直接移除音源。
  Future<void> _confirmRemovePlugin(PluginSource src) async {
    final ok = await showFullConfirm(
      context,
      title: tr('删除插件「{name}」', {'name': src.name}),
      message: tr('将移除该插件及其本机配置，删除后无法恢复。'),
      okLabel: tr('删除'),
    );
    if (ok != true || !mounted) return;
    try {
      await ref.read(pluginManagerProvider.notifier).remove(src.id);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('删除失败：{e}', {'e': localizeError(e)})),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _updateAll() async {
    final sources = ref
        .read(pluginManagerProvider)
        .sources
        .where((s) => s.updateAvailable);
    if (sources.isEmpty) return;
    for (final s in sources) {
      await _updateOne(s);
    }
  }

  Future<void> _addPlugin() async {
    if (_installing) return;
    final url = await showFullInput(
      context,
      title: tr('添加插件'),
      hint: tr('插件脚本/订阅 URL'),
      okLabel: tr('安装'),
      keyboardType: TextInputType.url,
    );
    if (url == null || url.isEmpty || !mounted) return;
    _installCancelled = false;
    setState(() => _installing = true);
    try {
      final result = await ref
          .read(pluginManagerProvider.notifier)
          .installFromUrl(url, cancelled: () => _installCancelled);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.success
                ? tr('已安装 {names}', {'names': result.names.join('、')})
                : tr('安装失败：{errors}', {
                    'errors': localizeMessage(result.errors.join('；')),
                  }),
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } on PluginInstallCancelled {
      // 用户返回已取消：静默终止，不再弹失败提示
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('安装失败：{e}', {'e': localizeError(e)}))),
        );
      }
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final list = ref.watch(pluginManagerProvider);
    final sources = list.sources;
    final subs = ref.watch(pluginSubscriptionsProvider);
    final updateCount = sources.where((s) => s.updateAvailable).length;

    final header = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 4 * s),
          child: Row(
            children: [
              BackChip(scale: s),
              SizedBox(width: 2 * s),
              Expanded(
                child: Text(
                  tr('插件管理'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15 * s,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  tooltip: tr('检测全部更新'),
                  onPressed: _checking ? null : _checkAllUpdates,
                  padding: EdgeInsets.all(4 * s),
                  constraints: BoxConstraints(
                    minWidth: 34 * s,
                    minHeight: 34 * s,
                  ),
                  icon: _checking
                      ? SizedBox(
                          width: 16 * s,
                          height: 16 * s,
                          child: CircularProgressIndicator(strokeWidth: 2 * s),
                        )
                      : Icon(Icons.sync_rounded, size: 20 * s),
                ),
              ),
              PressableScale(
                pressScale: 0.88,
                child: IconButton(
                  tooltip: tr('添加插件'),
                  onPressed: _installing ? null : _addPlugin,
                  padding: EdgeInsets.all(4 * s),
                  constraints: BoxConstraints(
                    minWidth: 34 * s,
                    minHeight: 34 * s,
                  ),
                  icon: _installing
                      ? SizedBox(
                          width: 20 * s,
                          height: 20 * s,
                          child: CircularProgressIndicator(strokeWidth: 2 * s),
                        )
                      : Icon(Icons.add_circle_outline_rounded, size: 22 * s),
                ),
              ),
            ],
          ),
        ),
        if (updateCount > 0)
          Padding(
            padding: EdgeInsets.only(
              left: 16 * s,
              right: 16 * s,
              bottom: 4 * s,
            ),
            child: SizedBox(
              width: double.infinity,
              child: PressableScale(
                pressScale: 0.92,
                child: FilledButton.tonal(
                  onPressed: _updateAll,
                  style: FilledButton.styleFrom(
                    backgroundColor: kAccent,
                    foregroundColor: Colors.white,
                    minimumSize: Size(0, 34 * s),
                    padding: EdgeInsets.symmetric(vertical: 6 * s),
                  ),
                  child: Text(
                    tr('一键更新 {count} 个插件', {'count': updateCount}),
                    style: TextStyle(fontSize: 12 * s),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    // 已绑定网盘的伪音源行（未绑定不显示），追加在插件行之后
    final cloudRows = <String>[
      for (final p in cloudProviders)
        if ((_cloudAccountCounts[p.id] ?? 0) > 0) p.id,
    ];
    Widget? body;
    if (sources.isEmpty && cloudRows.isEmpty) {
      body = Column(
        children: [
          header,
          Expanded(
            child: Center(
              child: Text(
                tr('暂无插件\n点右上角 + 添加在线音源'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12 * s,
                  height: 1.8,
                  color: Colors.white.withValues(alpha: 0.4),
                ),
              ),
            ),
          ),
        ],
      );
    } else {
      body = SteppedListView(
        header: header,
        headerExtent: updateCount > 0 ? 96 : 56,
        itemCount: sources.length + cloudRows.length,
        itemBuilder: (context, i) => i < sources.length
            ? _pluginTile(sources[i], s: s, subs: subs)
            : _cloudTile(cloudRows[i - sources.length], s: s),
      );
    }
    // 安装中允许返回，但返回语义 = 取消导入：终止后台安装，
    // 避免页面已退安装仍在跑且无任何结果反馈（对齐移动端「返回=取消导入」）
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _installing) _installCancelled = true;
      },
      child: Scaffold(body: SafeArea(child: body)),
    );
  }

  /// 窄表盘适配的紧凑开关：FittedBox 缩放到行内小尺寸，不再挤占标题宽度
  Widget _compactSwitch({
    required bool value,
    required ValueChanged<bool>? onChanged,
    required double s,
  }) {
    return SizedBox(
      width: 40 * s,
      height: 30 * s,
      child: FittedBox(
        child: Switch(
          value: value,
          activeThumbColor: kAccent,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          onChanged: onChanged,
        ),
      ),
    );
  }

  /// 行尾小图标按钮（32*s 触达区，替代默认 48dp IconButton）
  Widget _tinyIconButton({
    required IconData icon,
    required double s,
    required String tooltip,
    required VoidCallback? onPressed,
    Color color = Colors.white54,
  }) {
    return PressableScale(
      pressScale: 0.88,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.all(4 * s),
        constraints: BoxConstraints.tightFor(width: 32 * s, height: 32 * s),
        iconSize: 18 * s,
        icon: Icon(icon, color: color),
      ),
    );
  }

  Widget _rowTag({
    required String label,
    required Color color,
    required double s,
  }) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 4 * s, vertical: 1 * s),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.5),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.clip,
        style: TextStyle(
          fontSize: 9.5 * s,
          height: 1.2,
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  /// 网盘伪音源行：圆形图标 + 名称/状态 + 紧凑开关 + 删除（解绑整页确认）
  Widget _cloudTile(String providerId, {required double s}) {
    final name = cloudProviders
        .where((p) => p.id == providerId)
        .map((p) => p.displayName)
        .firstOrNull;
    final displayName = name == null ? providerId : tr(name);
    final count = _cloudAccountCounts[providerId] ?? 0;
    final enabled = !_cloudDisabled.contains(providerId);
    final desc = enabled ? tr('已绑定 {n} 个账号', {'n': count}) : tr('已关闭');
    return SteppedPill(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 5 * s),
        child: Row(
          children: [
            Container(
              width: 36 * s,
              height: 36 * s,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: kDangerStrong,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.cloud_outlined,
                size: 18 * s,
                color: Colors.white,
              ),
            ),
            SizedBox(width: 8 * s),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14 * s,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      SizedBox(width: 4 * s),
                      _rowTag(label: tr('网盘'), color: kDanger, s: s),
                    ],
                  ),
                  SizedBox(height: 1 * s),
                  Text(
                    'v1.0.0 · 小奇 · $desc',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5 * s,
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: 2 * s),
            _compactSwitch(
              value: enabled,
              onChanged: (_) => _toggleCloudSource(providerId),
              s: s,
            ),
            _tinyIconButton(
              icon: Icons.more_horiz_rounded,
              s: s,
              tooltip: tr('更多操作'),
              color: Colors.white.withValues(alpha: 0.65),
              onPressed: () => _showCloudMore(providerId, desc),
            ),
          ],
        ),
      ),
    );
  }

  /// 插件行：名称/版本 + 紧凑开关 + 更多操作（更新/删除收进整页选择，避免窄屏挤压标题）
  Widget _pluginTile(
    PluginSource src, {
    required double s,
    required List<PluginSubscription> subs,
  }) {
    final hasUpdate = src.updateAvailable;
    final updating = _updating.contains(src.id);
    final subTag = pluginSubTagInfo(src, subs);
    return SteppedPill(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 5 * s),
        child: Row(
          children: [
            Container(
              width: 36 * s,
              height: 36 * s,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: src.format == PluginFormat.anime ? kPurple : kBlue,
                shape: BoxShape.circle,
              ),
              child: Text(
                src.name.isEmpty
                    ? '?'
                    : src.name.characters.first.toUpperCase(),
                style: TextStyle(
                  fontSize: 16 * s,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
            SizedBox(width: 8 * s),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          src.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14 * s,
                            fontWeight: FontWeight.w600,
                            color: hasUpdate ? kDanger : Colors.white,
                          ),
                        ),
                      ),
                      if (subTag != null) ...[
                        SizedBox(width: 4 * s),
                        _rowTag(label: subTag.label, color: kWarning, s: s),
                      ],
                    ],
                  ),
                  SizedBox(height: 1 * s),
                  Text(
                    hasUpdate
                        ? tr('有更新 v{version} → 检测到新版本', {
                            'version': src.version,
                          })
                        : 'v${src.version}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5 * s,
                      color: hasUpdate
                          ? kDanger
                          : Colors.white.withValues(alpha: 0.45),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: 2 * s),
            // 行外固定只展示「开关 + 更多」；更新/删除等操作收进二级更多页
            _compactSwitch(
              value: src.enabled,
              onChanged: updating
                  ? null
                  : (v) => ref
                        .read(pluginManagerProvider.notifier)
                        .toggleEnabled(src.id),
              s: s,
            ),
            if (updating)
              SizedBox(
                width: 32 * s,
                height: 32 * s,
                child: Center(
                  child: SizedBox(
                    width: 16 * s,
                    height: 16 * s,
                    child: CircularProgressIndicator(strokeWidth: 2 * s),
                  ),
                ),
              )
            else
              _tinyIconButton(
                icon: Icons.more_horiz_rounded,
                s: s,
                tooltip: tr('更多操作'),
                color: Colors.white.withValues(alpha: 0.65),
                onPressed: () => _showPluginMore(src),
              ),
          ],
        ),
      ),
    );
  }

  /// 二级「更多」页：标题 + 状态说明 + 纵向操作按钮（整页弹层，手表上更好点）
  Future<String?> _showMorePage({
    required String title,
    required String subtitle,
    required List<({String value, String label, bool primary})> actions,
  }) {
    return showFullDialog<String>(
      context: context,
      builder: (ctx) {
        final s = ctx.watchScale();
        return FullDialogScaffold(
          title: title,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                subtitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5 * s,
                  height: 1.4,
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),
              SizedBox(height: 14 * s),
              for (final a in actions) ...[
                FullDialogButton(
                  label: a.label,
                  primary: a.primary,
                  onPressed: () => Navigator.of(ctx).pop(a.value),
                ),
                SizedBox(height: 8 * s),
              ],
            ],
          ),
          actions: [
            FullDialogButton(
              label: tr('关闭'),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        );
      },
    );
  }

  /// 网盘伪音源「更多」：删除网盘音源（解绑全部账号，仍需二次确认）
  Future<void> _showCloudMore(String providerId, String desc) async {
    final rawName = cloudProviders
        .where((p) => p.id == providerId)
        .map((p) => p.displayName)
        .firstOrNull;
    final name = rawName == null ? providerId : tr(rawName);
    final picked = await _showMorePage(
      title: name,
      subtitle: 'v1.0.0 · 小奇 · $desc',
      actions: [(value: 'delete', label: tr('删除网盘音源'), primary: false)],
    );
    if (picked == 'delete' && mounted) {
      await _removeCloudSource(providerId);
    }
  }

  /// 插件「更多」：更新到新版本 / 删除插件（行外不再放更新/删除按钮）
  Future<void> _showPluginMore(PluginSource src) async {
    final hasUpdate = src.updateAvailable;
    final picked = await _showMorePage(
      title: src.name,
      subtitle: hasUpdate
          ? tr('有更新 v{version} → 检测到新版本', {'version': src.version})
          : 'v${src.version}',
      actions: [
        if (hasUpdate) (value: 'update', label: tr('更新到新版本'), primary: true),
        (value: 'delete', label: tr('删除插件'), primary: false),
      ],
    );
    if (picked == null || !mounted) return;
    if (picked == 'update') {
      await _updateOne(src);
    } else if (picked == 'delete') {
      await _confirmRemovePlugin(src);
    }
  }
}
