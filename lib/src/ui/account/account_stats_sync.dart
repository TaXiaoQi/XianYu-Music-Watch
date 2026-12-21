part of 'account_view.dart';

class _ListenStatsCard extends ConsumerStatefulWidget {
  const _ListenStatsCard();

  @override
  ConsumerState<_ListenStatsCard> createState() => _ListenStatsCardState();
}

class _ListenStatsCardState extends ConsumerState<_ListenStatsCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(listenStatsProvider.notifier).refresh());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final stats = ref.watch(listenStatsProvider);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 12 * s, vertical: 10 * s),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12 * s),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.graphic_eq_rounded, size: 15 * s, color: kAccentSoft),
              SizedBox(width: 6 * s),
              Text(
                tr('听歌时长'),
                style: TextStyle(fontSize: 13 * s, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          SizedBox(height: 8 * s),
          Row(
            children: [
              _statItem(tr('今日'), formatListenDuration(stats.displayDaily), s),
              _statItem(tr('本周'), formatListenDuration(stats.displayWeekly), s),
              _statItem(tr('累计'), formatListenDuration(stats.displayTotal), s),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statItem(String label, String value, double s) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5 * s,
              fontWeight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.92),
            ),
          ),
          SizedBox(height: 2 * s),
          Text(
            label,
            style: TextStyle(
              fontSize: 10 * s,
              color: Colors.white.withValues(alpha: 0.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncCard extends ConsumerWidget {
  const _SyncCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.watchScale();
    final sync = ref.watch(syncProvider);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(12 * s, 8 * s, 12 * s, 12 * s),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12 * s),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cloud_sync_rounded, size: 15 * s, color: kAccentSoft),
              SizedBox(width: 6 * s),
              Text(
                tr('云同步'),
                style: TextStyle(fontSize: 13 * s, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              Text(
                tr('自动同步'),
                style: TextStyle(
                  fontSize: 11 * s,
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),
              SizedBox(
                height: 32 * s,
                width: 52 * s,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Switch(
                    value: sync.autoSync,
                    activeThumbColor: kAccent,
                    onChanged: (v) =>
                        ref.read(syncProvider.notifier).setAutoSync(v),
                  ),
                ),
              ),
            ],
          ),
          Row(
            children: [
              if (sync.syncing) ...[
                SizedBox(
                  width: 12 * s,
                  height: 12 * s,
                  child: CircularProgressIndicator(
                    strokeWidth: 2 * s,
                    color: kAccentSoft,
                  ),
                ),
                SizedBox(width: 6 * s),
                Text(
                  tr('同步中…'),
                  style: TextStyle(fontSize: 11 * s, color: kAccentSoft),
                ),
              ] else
                Expanded(
                  child: Text(
                    sync.lastSyncAt == null
                        ? tr('尚未同步')
                        : tr('上次同步 {time}', {
                            'time': _fmtTime(sync.lastSyncAt!),
                          }),
                    style: TextStyle(
                      fontSize: 11 * s,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                ),
            ],
          ),
          if (sync.error != null) ...[
            SizedBox(height: 4 * s),
            Text(
              localizeMessage(sync.error!),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10 * s, color: kDanger),
            ),
          ] else if (sync.lastSummary.isNotEmpty) ...[
            SizedBox(height: 4 * s),
            Text(
              localizeMessage(sync.lastSummary),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10 * s,
                color: Colors.white.withValues(alpha: 0.4),
              ),
            ),
          ],
          SizedBox(height: 10 * s),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 34 * s,
                  child: FilledButton.tonalIcon(
                    onPressed: sync.syncing
                        ? null
                        : () => ref.read(syncProvider.notifier).syncDownload(),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.10),
                      foregroundColor: kAccentSoft,
                      padding: EdgeInsets.symmetric(horizontal: 6 * s),
                    ),
                    icon: Icon(Icons.cloud_download_rounded, size: 15 * s),
                    label: Text(tr('手动下载'), style: TextStyle(fontSize: 11 * s)),
                  ),
                ),
              ),
              SizedBox(width: 8 * s),
              Expanded(
                child: SizedBox(
                  height: 34 * s,
                  child: FilledButton.tonalIcon(
                    onPressed: sync.syncing
                        ? null
                        : () => ref.read(syncProvider.notifier).syncUpload(),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.10),
                      foregroundColor: kAccentSoft,
                      padding: EdgeInsets.symmetric(horizontal: 6 * s),
                    ),
                    icon: Icon(Icons.cloud_upload_rounded, size: 15 * s),
                    label: Text(tr('手动上传'), style: TextStyle(fontSize: 11 * s)),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 6 * s),
          Text(
            tr('自动同步：登录后全量一次，之后每小时上传一次'),
            style: TextStyle(
              fontSize: 9.5 * s,
              color: Colors.white.withValues(alpha: 0.35),
            ),
          ),
        ],
      ),
    );
  }
}

String _fmtTime(DateTime t) {
  String p(int v) => v.toString().padLeft(2, '0');
  return '${p(t.month)}-${p(t.day)} ${p(t.hour)}:${p(t.minute)}';
}
