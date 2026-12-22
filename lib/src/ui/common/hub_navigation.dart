import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 独立模式根 PageView 当前页（0=功能 1=播放 2=歌词）。
final localHubPageProvider = StateProvider<int>((ref) => 1);

/// 独立模式播放页在功能页容器中的下标（0=功能 1=播放 2=歌词）
const int kHubPlayPageIndex = 1;

/// 从任意入口起播后回到根路由的播放页：清空压在根页之上的页面栈，
/// 并把根 PageView 切到播放页（含从搜索/榜单/本地库/网盘/歌单进入的场景）。
void openHubPlayer(BuildContext context) {
  ProviderScope.containerOf(
    context,
    listen: false,
  ).read(localHubPageProvider.notifier).state = kHubPlayPageIndex;
  Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
}
