import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../favorites/favorites_provider.dart';
import '../../core/settings.dart';
import '../../i18n/i18n.dart';
import '../../lyrics/lyric_model.dart';
import '../../lyrics/lyrics_repository.dart';
import '../../player/player_provider.dart';
import '../common/stepped_list.dart';
import '../common/root_back_scope.dart';
import '../home/cloud_playlists_page.dart';
import '../../core/watch_fit.dart';
import '../player/play_page_body.dart';
import '../player/cover_backdrop.dart';
import '../player/lyrics_view.dart';
import '../player/page_dots.dart';
import '../player/player_source.dart';
import '../account/account_view.dart';
import '../home/daily_recommend_page.dart';
import '../../plugin/plugin_provider.dart';
import '../online/search_page.dart';
import '../online/toplist_page.dart';
import '../link/link_page.dart';
import '../settings/settings_view.dart';
import 'local_library_view.dart';
import 'favorites_page.dart';
import '../common/theme_colors.dart';

final localHubPageProvider = StateProvider<int>((ref) => 1);

/// 独立模式播放页在功能页容器中的下标（0=功能 1=播放 2=歌词）
const int kHubPlayPageIndex = 1;

/// 从任意入口起播后回到根路由的播放页：清空压在根页之上的页面栈，
/// 并把根 PageView 切到播放页（含从搜索/榜单/本地库/网盘/歌单进入的场景）。
void openHubPlayer(BuildContext context) {
  ProviderScope.containerOf(context, listen: false)
      .read(localHubPageProvider.notifier)
      .state = kHubPlayPageIndex;
  Navigator.of(context, rootNavigator: true)
      .popUntil((route) => route.isFirst);
}

/// 条件入口：每日推荐/音源榜单需启用插件，其余常驻。
/// 条件项隐藏后其余项按自定义顺序紧缩排列（对齐桌面端
/// SidebarNavigation「先排序后过滤可见性」的消费逻辑）
bool _hubEntryEnabled(String id, bool hasPlugins) =>
    (id == 'daily' || id == 'toplist') ? hasPlugins : true;

/// 歌词结果携带请求时的曲目 key：切歌后新 Future 尚未完成期间，
/// Riverpod 保留的是上一首的旧值，页面据此判定「不匹配 → 暂不显示」。
final _localLyricsProvider =
    FutureProvider.autoDispose<({String? path, List<LyricLine> lines})>((
  ref,
) async {
  // 只依赖当前曲目（按引用比较），不能 watch 整个 playerProvider：
  // 播放进度每个 tick 都会产出新 PlaybackState，会导致歌词被反复重取。
  final cur = ref.watch(playerProvider.select((s) => s.current));
  if (cur == null) return (path: null, lines: const <LyricLine>[]);
  final lines = await ref.watch(lyricsRepositoryProvider).fetchLyrics(cur);
  return (path: cur.path, lines: lines);
});

class LocalMusicHub extends ConsumerStatefulWidget {
  const LocalMusicHub({super.key});

  @override
  ConsumerState<LocalMusicHub> createState() => _LocalMusicHubState();
}

class _LocalMusicHubState extends ConsumerState<LocalMusicHub> {
  late final PageController _pageCtrl;
  late int _page;
  ProviderSubscription<int>? _pageSub;

  @override
  void initState() {
    super.initState();
    // 与全局 provider 对齐初始页：联动/独立模式往返后 provider 可能停留在
    // 离开前的页（0/2），固定从 1 开始会让表冠守卫与显示页错位。
    final initial = ref.read(localHubPageProvider).clamp(0, 2);
    _page = initial;
    _pageCtrl = PageController(initialPage: initial);
    _pageSub = ref.listenManual(localHubPageProvider, (prev, next) {
      if (!mounted || next == _page) return;
      _pageCtrl.animateToPage(
        next,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _pageSub?.close();
    _pageCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final coverPath = ref.watch(
      playerProvider.select((s) => s.current?.coverPath),
    );
    final coverUrl = ref.watch(
      playerProvider.select((s) => s.current?.coverUrl),
    );
    return RootBackScope(
      pageCtrl: _pageCtrl,
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: CoverBackdrop(
                cover: CoverRef(filePath: coverPath, url: coverUrl),
              ),
            ),
            PageView(
              controller: _pageCtrl,
              onPageChanged: (i) {
                setState(() => _page = i);
                ref.read(localHubPageProvider.notifier).state = i;
              },
              children: [
                const _SourcePickerPage(),
                const _LocalPlayPage(),
                const _LocalLyricsPage(),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 10,
              child: Center(child: PageDots(count: 3, current: _page)),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourcePickerPage extends ConsumerStatefulWidget {
  const _SourcePickerPage();

  @override
  ConsumerState<_SourcePickerPage> createState() => _SourcePickerPageState();
}

class _SourcePickerPageState extends ConsumerState<_SourcePickerPage> {
  @override
  Widget build(BuildContext context) {
    final s = context.watchScale();
    final hasPlugins = ref
        .watch(pluginManagerProvider)
        .sources
        .any((p) => p.enabled);
    final order = normalizeHubEntryOrder(
      ref.watch(settingsProvider).valueOrNull?.hubEntryOrder,
    );
    final entries = <String, (Color, IconData, String, VoidCallback)>{
      'account': (
        const Color(0xFFE8A33D),
        Icons.account_circle_rounded,
        tr('账号'),
        () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const AccountView())),
      ),
      'daily': (
        const Color(0xFFE8694D),
        Icons.recommend_rounded,
        tr('每日推荐'),
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const DailyRecommendPage()),
        ),
      ),
      'toplist': (
        const Color(0xFF4A90D9),
        Icons.leaderboard_rounded,
        tr('音源榜单'),
        () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const TopListPage())),
      ),
      'favorites': (
        kAccent,
        Icons.favorite_rounded,
        tr('收藏'),
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const FavoritesPage()),
        ),
      ),
      'playlists': (
        const Color(0xFFD94A8C),
        Icons.queue_music_rounded,
        tr('歌单'),
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const CloudPlaylistsPage()),
        ),
      ),
      'local': (
        kAccent,
        Icons.library_music_rounded,
        tr('本地音乐'),
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const LocalLibraryView()),
        ),
      ),
      'search': (
        const Color(0xFF4A90D9),
        Icons.travel_explore_rounded,
        tr('搜索'),
        () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const OnlineSearchPage()),
        ),
      ),
      'settings': (
        const Color(0xFF5FA97C),
        Icons.settings_rounded,
        tr('设置'),
        () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SettingsView())),
      ),
    };
    // 按用户自定义顺序渲染（prefs 'hubEntryOrder'，缺省为磁盘默认顺序）
    final specs = <(Color, IconData, String, VoidCallback)>[
      for (final id in order)
        if (entries[id] case final e? when _hubEntryEnabled(id, hasPlugins))
          e,
    ];
    // 功能条统一配色：深灰实底胶囊 + 白字 + 彩色圆标（kSteppedTileBg）
    const tileFg = Color(0xFFFFFFFF);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: SteppedListView(
          itemCount: specs.length + 1,
          header: PageTitleHeader(tr('功能')),
          rotaryGuard: () => ref.read(localHubPageProvider) == 0,
          itemBuilder: (context, i) {
            if (i == 0) {
              return const LinkEntryTile(
                titleColor: tileFg,
                subtitleColor: Colors.white70,
                backgroundColor: kSteppedTileBg,
              );
            }
            final (color, icon, label, onTap) = specs[i - 1];
            return SteppedTile(
              leading: SteppedLeadCircle(
                color: color,
                child: Icon(icon, size: 22 * s, color: Colors.white),
              ),
              title: label,
              titleColor: tileFg,
              trailing: Icon(
                Icons.chevron_right_rounded,
                size: 22 * s,
                color: tileFg.withValues(alpha: 0.35),
              ),
              onTap: onTap,
              backgroundColor: kSteppedTileBg,
            );
          },
        ),
      ),
    );
  }
}

class _LocalPlayPage extends ConsumerWidget {
  const _LocalPlayPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(playerProvider);
    final vol = ref.watch(volumeProvider);
    final cur = st.current;
    final liked = cur == null
        ? null
        : ref.watch(favoritesProvider).contains(cur.path);
    return PlayPageBody(
      sourceBuilder: () =>
          LocalPlayerSource(st, ref.read(playerProvider.notifier), vol, liked),
      emptyText: tr('还没有在播的歌'),
      emptyActionLabel: tr('无音乐，去选歌'),
      onEmptyAction: () => ref.read(localHubPageProvider.notifier).state = 0,
      rotaryGuard: () => ref.read(localHubPageProvider) == 1,
    );
  }
}

class _LocalLyricsPage extends ConsumerWidget {
  const _LocalLyricsPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(playerProvider);
    final curPath = st.current?.path;
    final lyricsAsync = ref.watch(_localLyricsProvider);
    final data = lyricsAsync.valueOrNull;
    // 旧曲目的歌词缓存值（切歌加载中）与当前曲目不一致时不展示，避免串歌词
    final matched = curPath != null && data != null && data.path == curPath;
    final lines = matched ? data.lines : const <LyricLine>[];
    final loading = curPath != null &&
        (!matched || (lines.isEmpty && lyricsAsync.isLoading));
    return LyricsView(
      lines: lines,
      emptyText: loading ? '歌词加载中…' : '暂无歌词',
      position: st.position,
      isPlaying: st.isPlaying,
      onSeek: (secs) => ref.read(playerProvider.notifier).seek(secs),
      rotaryGuard: () => ref.read(localHubPageProvider) == 2,
    );
  }
}
