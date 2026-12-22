part of 'settings_view.dart';

class _BackupPage extends ConsumerStatefulWidget {
  const _BackupPage();

  @override
  ConsumerState<_BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<_BackupPage> {
  bool _busy = false;

  Future<String> _export() async {
    final service = ref.read(watchBackupProvider);
    return service.exportJson();
  }

  Future<void> _saveLocal() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final json = await _export();
      await ref.read(watchBackupStorageProvider).save(json);
      if (!mounted) return;
      showWatchToast(context, tr('已保存到本地'));
    } catch (e) {
      if (!mounted) return;
      showWatchToast(context, tr('保存失败：{e}', {'e': localizeError(e)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pushToPhone() async {
    if (_busy) return;
    final link = ref.read(linkControllerProvider);
    if (link.phase != LinkPhase.connected) {
      showWatchToast(context, tr('未连接手机，请先在「联动」连接'));
      return;
    }
    setState(() => _busy = true);
    try {
      final json = await _export();
      final result = await ref
          .read(linkControllerProvider.notifier)
          .pushBackup(name: watchBackupFileName(), content: json);
      if (!mounted) return;
      switch (result) {
        case LinkController.backupPushSaved:
          showWatchToast(context, tr('已完成：手机已保存备份'));
        case LinkController.backupPushCancelled:
          showWatchToast(context, tr('已取消：手机端未保存'));
        case LinkController.backupPushTimeout:
          showWatchToast(context, tr('推送超时，请确认手机已处理'));
        default:
          showWatchToast(context, tr('推送失败：未收到回应'));
      }
    } catch (e) {
      if (!mounted) return;
      showWatchToast(context, tr('推送失败：{e}', {'e': localizeError(e)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreLocal() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final json = await ref.read(watchBackupStorageProvider).readLatest();
      if (!mounted) return;
      if (json == null) {
        showWatchToast(context, tr('未找到本地备份，请先「保存到本地」'));
        return;
      }
      final result = await ref.read(watchBackupProvider).importJson(json);
      if (!mounted) return;
      final favCount = (jsonNumOrNull(result['favorites']) ?? 0).toInt();
      final plCount = (jsonNumOrNull(result['playlists']) ?? 0).toInt();
      final pluginCount = (jsonNumOrNull(result['plugins']) ?? 0).toInt();
      final parts = <String>[
        if (favCount > 0) tr('收藏 {n} 条', {'n': favCount}),
        if (plCount > 0) tr('歌单 {n} 个', {'n': plCount}),
        if (pluginCount > 0) tr('插件 {n} 个', {'n': pluginCount}),
        if ((jsonNumOrNull(result['settings']) ?? 0) > 0) tr('设置'),
      ];
      if (parts.isEmpty) {
        showWatchToast(context, tr('恢复完成：无新数据需要导入'));
      } else {
        showWatchToast(context, tr('已恢复 {items}', {'items': parts.join('、')}));
      }
    } catch (e) {
      if (!mounted) return;
      showWatchToast(context, tr('恢复失败：{e}', {'e': localizeError(e)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final link = ref.watch(linkControllerProvider);

    final rows = <Widget>[
      _rowPill(
        s,
        leading: _iconBubble(s, kBlue, Icons.watch_rounded),
        title: tr('推送给手机'),
        subtitle: link.phase == LinkPhase.connected
            ? tr('已连接 {name}，发送后将等待回执', {
                'name': link.phoneName.isEmpty ? tr('手机') : link.phoneName,
              })
            : tr('未连接手机，请在「联动」连接后再试'),
        trailing: _busy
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
        onTap: _busy || link.phase != LinkPhase.connected ? null : _pushToPhone,
      ),
      _rowPill(
        s,
        leading: _iconBubble(s, kGreen, Icons.save_alt_rounded),
        title: tr('保存到本地'),
        subtitle: tr('生成备份文件保存到腕上端文档目录'),
        trailing: Icon(
          Icons.chevron_right_rounded,
          size: 22 * s,
          color: Colors.white.withValues(alpha: 0.38),
        ),
        onTap: _busy ? null : _saveLocal,
      ),
      _rowPill(
        s,
        leading: _iconBubble(
          s,
          kLavender,
          Icons.settings_backup_restore_rounded,
        ),
        title: tr('从本地恢复'),
        subtitle: tr('读取最新本地备份，恢复收藏、歌单、插件的本机设置'),
        trailing: _busy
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
        onTap: _busy ? null : _restoreLocal,
      ),
    ];

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: SteppedListView(
          header: PageTitleHeader(tr('备份'), showBack: true),
          itemCount: rows.length,
          rowExtent: (_) => 62 * s,
          itemBuilder: (context, i) => rows[i],
        ),
      ),
    );
  }
}

/// 备份/日志页通用的圆形前置图标
Widget _iconBubble(double s, Color color, IconData icon) {
  return Container(
    width: 36 * s,
    height: 36 * s,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    child: Icon(icon, size: 20 * s, color: Colors.white),
  );
}

class _LogsPage extends ConsumerStatefulWidget {
  const _LogsPage();

  @override
  ConsumerState<_LogsPage> createState() => _LogsPageState();
}

class _LogsPageState extends ConsumerState<_LogsPage> {
  bool _busy = false;

  Future<void> _saveLocal() async {
    if (_busy) return;
    if (AppLog.isEmpty) {
      showWatchToast(context, tr('暂无日志'));
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(watchLogExportProvider).save(AppLog.exportText());
      if (!mounted) return;
      showWatchToast(context, tr('已保存到本地'));
    } catch (e) {
      if (!mounted) return;
      showWatchToast(context, tr('保存失败：{e}', {'e': localizeError(e)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pushToPhone() async {
    if (_busy) return;
    final link = ref.read(linkControllerProvider);
    if (link.phase != LinkPhase.connected) {
      showWatchToast(context, tr('未连接手机，请先在「联动」连接'));
      return;
    }
    if (AppLog.isEmpty) {
      showWatchToast(context, tr('暂无日志'));
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(linkControllerProvider.notifier)
          .pushLogFile(
            name: ref.read(watchLogExportProvider).suggestedFileName,
            content: AppLog.exportText(),
          );
      if (!mounted) return;
      switch (result) {
        case LinkController.backupPushSaved:
          showWatchToast(context, tr('已完成：手机已收到日志'));
        case LinkController.backupPushCancelled:
          showWatchToast(context, tr('已取消：手机端未处理'));
        case LinkController.backupPushTimeout:
          showWatchToast(context, tr('推送超时，请确认手机已处理'));
        default:
          showWatchToast(context, tr('推送失败：未收到回应'));
      }
    } catch (e) {
      if (!mounted) return;
      showWatchToast(context, tr('推送失败：{e}', {'e': localizeError(e)}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final link = ref.watch(linkControllerProvider);

    final rows = <Widget>[
      _rowPill(
        s,
        leading: _iconBubble(s, kBlue, Icons.watch_rounded),
        title: tr('推送给手机'),
        subtitle: link.phase == LinkPhase.connected
            ? tr('已连接 {name}，发送后将等待回执', {
                'name': link.phoneName.isEmpty ? tr('手机') : link.phoneName,
              })
            : tr('未连接手机，请在「联动」连接后再试'),
        trailing: _busy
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
        onTap: _busy || link.phase != LinkPhase.connected ? null : _pushToPhone,
      ),
      _rowPill(
        s,
        leading: _iconBubble(s, kGreen, Icons.save_alt_rounded),
        title: tr('保存到本地'),
        subtitle: tr('生成日志文件保存到腕上端文档目录'),
        trailing: Icon(
          Icons.chevron_right_rounded,
          size: 22 * s,
          color: Colors.white.withValues(alpha: 0.38),
        ),
        onTap: _busy ? null : _saveLocal,
      ),
    ];

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: SteppedListView(
          header: PageTitleHeader(tr('日志'), showBack: true),
          itemCount: rows.length,
          rowExtent: (_) => 62 * s,
          itemBuilder: (context, i) => rows[i],
        ),
      ),
    );
  }
}
