part of 'settings_view.dart';

class _AboutPage extends ConsumerStatefulWidget {
  const _AboutPage();

  @override
  ConsumerState<_AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends ConsumerState<_AboutPage> {
  bool _checking = false;

  Future<void> _checkUpdate() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final latest = await fetchWatchLatest(ref);
      if (!mounted) return;
      if (latest == null || !hasNewVersion(latest)) {
        showWatchToast(
          context,
          tr('当前已是最新版本（v{version}）', {'version': kAppVersion}),
        );
        return;
      }
      await showUpdatePage(
        context,
        latest,
        onUpdate: () => toastUpdateOnPhone(context),
      );
    } catch (e) {
      if (mounted) {
        showWatchToast(context, tr('检查更新失败：{e}', {'e': localizeError(e)}));
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final cfg =
        ref.watch(aboutConfigProvider).valueOrNull ?? const WatchAboutConfig();
    final projectUrl = cfg.projectUrl.isNotEmpty
        ? cfg.projectUrl
        : kWatchProjectUrl;

    final rows = <Widget>[
      _rowPill(
        s,
        leading: Icon(
          Icons.system_update_alt_rounded,
          size: 24 * s,
          color: kAccent,
        ),
        title: tr('版本更新'),
        subtitle: _checking
            ? tr('正在检查…')
            : tr('v{version} · {action}', {
                'version': kAppVersion,
                'action': tr('检查更新'),
              }),
        trailing: _checking
            ? SizedBox(
                width: 18 * s,
                height: 18 * s,
                child: CircularProgressIndicator(strokeWidth: 2 * s),
              )
            : Icon(
                Icons.chevron_right_rounded,
                size: 22 * s,
                color: Colors.white.withValues(alpha: 0.38),
              ),
        onTap: _checking ? null : _checkUpdate,
      ),
      if (cfg.officialSiteUrl.isNotEmpty)
        _aboutLink(
          s,
          icon: Icons.language_rounded,
          label: tr('前往官网'),
          sub: cfg.officialSiteUrl,
          onTap: () =>
              _aboutOpenExternal(context, tr('前往官网'), cfg.officialSiteUrl),
        ),
      if (cfg.joinGroupUrl.isNotEmpty)
        _aboutLink(
          s,
          icon: Icons.group_rounded,
          label: tr('加入群组'),
          sub: tr('与开发者和玩友交流'),
          onTap: () =>
              _aboutOpenExternal(context, tr('加入群组'), cfg.joinGroupUrl),
        ),
      _aboutLink(
        s,
        icon: Icons.code_rounded,
        label: tr('项目地址'),
        sub: projectUrl.replaceFirst('https://', ''),
        onTap: () => _aboutOpenExternal(context, tr('项目仓库'), projectUrl),
      ),
      _aboutLink(
        s,
        icon: Icons.book_rounded,
        label: tr('参考项目'),
        sub: tr('借鉴的优秀开源项目'),
        onTap: () => _aboutShowReferenceProjects(
          context,
          cfg.referenceProjects.isNotEmpty
              ? cfg.referenceProjects
              : _defaultWatchReferenceProjects,
        ),
      ),
      _aboutLink(
        s,
        icon: Icons.favorite_rounded,
        label: tr('致谢名单'),
        sub: cfg.acknowledgements.isEmpty ? tr('暂无致谢名单') : tr('感谢以下项目的贡献者'),
        onTap: () => _aboutShowAcknowledgements(context, cfg.acknowledgements),
      ),
      _rowPill(
        s,
        leading: Icon(Icons.verified_rounded, size: 24 * s, color: kBlue),
        title: tr('开发者'),
        subtitle: tr('小奇'),
      ),
      Center(
        child: Text(
          tr('© 2026 弦予音乐 · 源码可见协议 XSAL-1.2'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 9.5 * s,
            color: Colors.white.withValues(alpha: 0.32),
          ),
        ),
      ),
      Center(
        child: Text(
          tr('粤ICP备2026149270号-3A'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 9.5 * s,
            color: Colors.white.withValues(alpha: 0.32),
          ),
        ),
      ),
    ];

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: SteppedListView(
          header: Padding(
            padding: EdgeInsets.symmetric(horizontal: 4 * s),
            child: Row(
              children: [
                SizedBox(width: 48 * s, child: const BackButton()),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6 * s),
                        child: Container(
                          width: 22 * s,
                          height: 22 * s,
                          color: kPureWhite,
                          padding: EdgeInsets.all(3 * s),
                          child: Image.asset(
                            'assets/img/splash_logo.png',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                      SizedBox(width: 6 * s),
                      Text(
                        tr('关于'),
                        style: TextStyle(
                          fontSize: 14 * s,
                          fontWeight: FontWeight.w700,
                          color: Colors.white.withValues(alpha: 0.9),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: 48 * s),
              ],
            ),
          ),
          itemCount: rows.length,
          itemBuilder: (context, i) => rows[i],
        ),
      ),
    );
  }

  Future<void> _aboutOpenExternal(
    BuildContext context,
    String label,
    String url,
  ) async {
    var opened = false;
    final u = url.trim();
    if (u.isNotEmpty) {
      try {
        opened = await launchUrl(
          Uri.parse(u),
          mode: LaunchMode.externalApplication,
        );
      } catch (e) {
        AppLog.debug('about', '打开外部链接失败: $e');
        opened = false;
      }
    }
    if (opened || !context.mounted) return;
    // 手表无可用浏览器/无法打开时回落为提示去手机端打开
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('请在手机端打开：{label}', {'label': label})),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _aboutShowAcknowledgements(BuildContext context, List<AboutAck> acks) {
    final s = context.watchScale();
    unawaited(
      showFullDialog<void>(
        context: context,
        builder: (context) => FullDialogScaffold(
          title: tr('致谢名单'),
          content: acks.isEmpty
              ? Text(
                  tr('暂无致谢名单'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12 * s,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final a in acks)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 4 * s),
                        child: Center(
                          child: Text(
                            a.name,
                            style: TextStyle(
                              fontSize: 13 * s,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
          actions: [
            FullDialogButton(
              label: tr('知道了'),
              primary: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  static const List<AboutAck> _defaultWatchReferenceProjects = [
    AboutAck(
      name: '弦予音乐移动端',
      url: 'https://github.com/TaXiaoQi/XianYu-Music-Mobile',
    ),
  ];

  void _aboutShowReferenceProjects(BuildContext context, List<AboutAck> items) {
    final s = context.watchScale();
    unawaited(
      showFullDialog<void>(
        context: context,
        builder: (context) => FullDialogScaffold(
          title: tr('参考项目'),
          content: items.isEmpty
              ? Text(
                  tr('暂无参考项目'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12 * s,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final a in items)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: 4 * s),
                        child: Center(
                          child: Text(
                            a.name,
                            style: TextStyle(
                              fontSize: 13 * s,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
          actions: [
            FullDialogButton(
              label: tr('知道了'),
              primary: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
