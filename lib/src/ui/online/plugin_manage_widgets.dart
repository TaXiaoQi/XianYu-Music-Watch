part of 'plugin_manage_page.dart';

extension _PluginManageWidgets on _PluginManagePageState {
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

  /// 网盘伪音源副标题：版本号取运行时常量，作者名走本地化。
  String _metaLine(String desc) => tr('v{version} · {author} · {desc}', {
    'version': kAppVersion,
    'author': tr('小奇'),
    'desc': desc,
  });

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
                    _metaLine(desc),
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
}
