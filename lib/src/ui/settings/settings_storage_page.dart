part of 'settings_view.dart';

/// 手表独立存储管理页：分类统计与清理由 Core `storage_manager` 统一执行。
class _StoragePage extends ConsumerStatefulWidget {
  const _StoragePage();

  @override
  ConsumerState<_StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends ConsumerState<_StoragePage> {
  StorageReportInfo? _report;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    try {
      final report = await ref
          .read(storageManagementServiceProvider)
          .loadReport();
      if (!mounted) return;
      setState(() {
        _report = report;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = localizeError(e);
      });
    }
  }

  Future<bool> _confirmAction({
    required String title,
    required String body,
  }) async {
    final ok = await showFullDialog<bool>(
      context: context,
      builder: (context) => FullDialogScaffold(
        title: title,
        content: Text(
          body,
          style: TextStyle(fontSize: context.watchScale() * 14),
        ),
        actions: [
          FullDialogButton(
            label: tr('取消'),
            onPressed: () => Navigator.pop(context, false),
          ),
          FullDialogButton(
            label: tr('清理'),
            primary: true,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _runBusy(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) {
        showWatchToast(context, tr('操作失败：{e}', {'e': localizeError(e)}));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearOne(StorageCategoryInfo item) async {
    if (!item.clearable || _busy) return;
    final ok = await _confirmAction(
      title: tr('清理{name}', {'name': _categoryLabel(item.id)}),
      body: tr('预计释放 {size}，不影响歌曲文件、歌单和曲库数据库。', {
        'size': formatStorageBytes(item.bytes),
      }),
    );
    if (!ok || !mounted) return;
    await _runBusy(() async {
      final res = await ref
          .read(storageManagementServiceProvider)
          .clearCategory(item.id);
      await _reload();
      if (!mounted) return;
      showWatchToast(
        context,
        res.ok
            ? tr('已释放 {size}', {'size': formatStorageBytes(res.freedBytes)})
            : tr('部分文件未能清理，可稍后重试'),
      );
    });
  }

  Future<void> _clearAll() async {
    if (_busy) return;
    final report = _report;
    final size = report == null
        ? ''
        : formatStorageBytes(report.clearableBytes);
    final ok = await _confirmAction(
      title: tr('清理全部缓存'),
      body: tr('将清理全部安全缓存（约 {size}）并重置封面索引，不会删除歌曲、歌单或数据库。', {'size': size}),
    );
    if (!ok || !mounted) return;
    await _runBusy(() async {
      final res = await ref.read(storageManagementServiceProvider).clearAll();
      await _reload();
      if (!mounted) return;
      showWatchToast(
        context,
        res.allOk
            ? tr('已释放 {size}', {'size': formatStorageBytes(res.freedBytes)})
            : tr('部分缓存未能清理，可稍后重试'),
      );
    });
  }

  Future<void> _vacuum() async {
    if (_busy) return;
    await _runBusy(() async {
      final res = await ref
          .read(storageManagementServiceProvider)
          .vacuumDatabase();
      await _reload();
      if (!mounted) return;
      showWatchToast(
        context,
        tr('数据库压缩完成，节省 {size}', {'size': formatStorageBytes(res.savedBytes)}),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final report = _report;
    final rows = <Widget>[];

    if (_loading && report == null) {
      rows.add(
        _actionRow(
          s: s,
          icon: Icon(Icons.hourglass_top_rounded, size: 24 * s),
          title: tr('正在统计…'),
          subtitle: tr('计算各缓存分类占用'),
        ),
      );
    } else if (_error != null && report == null) {
      rows.add(
        _actionRow(
          s: s,
          icon: Icon(Icons.error_outline_rounded, size: 24 * s, color: kAccent),
          title: tr('统计失败'),
          subtitle: _error,
          onTap: () {
            setState(() {
              _loading = true;
              _error = null;
            });
            unawaited(_reload());
          },
        ),
      );
    } else {
      rows.addAll(<Widget>[
        _actionRow(
          s: s,
          icon: Icon(
            _busy ? Icons.sync_rounded : Icons.refresh_rounded,
            size: 24 * s,
            color: kSkyBlue,
          ),
          title: tr('可清理 {size}', {
            'size': formatStorageBytes(report?.clearableBytes ?? 0),
          }),
          subtitle: tr('已用合计 {size} · 点按刷新', {
            'size': formatStorageBytes(report?.totalBytes ?? 0),
          }),
          onTap: _busy
              ? null
              : () {
                  setState(() => _loading = true);
                  unawaited(_reload());
                },
        ),
        _actionRow(
          s: s,
          icon: Icon(
            Icons.cleaning_services_rounded,
            size: 24 * s,
            color: kAccent,
          ),
          title: tr('一键清理全部缓存'),
          subtitle: tr('不含歌曲、歌单和曲库数据库'),
          trailing: Text(
            formatStorageBytes(report?.clearableBytes ?? 0),
            style: TextStyle(
              fontSize: 12 * s,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          onTap: _busy ? null : _clearAll,
        ),
        for (final item in report?.categories ?? const <StorageCategoryInfo>[])
          _actionRow(
            s: s,
            icon: Icon(_categoryIcon(item.id), size: 24 * s, color: kCyan),
            title: _categoryLabel(item.id),
            subtitle: item.clearable
                ? tr('{n} 个文件 · 点按清理', {'n': item.files})
                : tr('{n} 个文件 · 曲库数据不清理', {'n': item.files}),
            trailing: Text(
              formatStorageBytes(item.bytes),
              style: TextStyle(
                fontSize: 12 * s,
                color: Colors.white.withValues(alpha: 0.75),
              ),
            ),
            onTap: item.clearable && !_busy ? () => _clearOne(item) : null,
          ),
        _actionRow(
          s: s,
          icon: Icon(Icons.compress_rounded, size: 24 * s, color: kAmber),
          title: tr('压缩曲库数据库'),
          subtitle: tr('整理空闲页减小体积，不删除任何数据'),
          onTap: _busy ? null : _vacuum,
        ),
      ]);
    }

    return _SteppedPage(title: tr('存储空间'), rows: rows);
  }
}

String _categoryLabel(String id) => switch (id) {
  'stream_cache' => tr('在线播放流缓存'),
  'remote_audio' => tr('远端音频缓存'),
  'video_background' => tr('视频背景缓存'),
  'cover_cache' => tr('封面图片缓存'),
  'online_images' => tr('在线封面缓存'),
  'artwork_cache' => tr('封面元数据缓存'),
  'sheet_cache' => tr('歌单详情缓存'),
  'temp_files' => tr('解密临时文件'),
  'opened_files' => tr('外部打开临时文件'),
  'library_snapshot' => tr('曲库快照文件'),
  'library_db' => tr('曲库数据库'),
  _ => id,
};

IconData _categoryIcon(String id) => switch (id) {
  'stream_cache' => Icons.stream_rounded,
  'remote_audio' => Icons.cloud_download_outlined,
  'cover_cache' => Icons.image_outlined,
  'sheet_cache' => Icons.queue_music_rounded,
  'temp_files' => Icons.description_outlined,
  'library_db' => Icons.storage_rounded,
  _ => Icons.folder_outlined,
};
