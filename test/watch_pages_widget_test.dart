import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xianyu_watch/src/core/screen_shape.dart';
import 'package:xianyu_watch/src/core/settings.dart';
import 'package:xianyu_watch/src/i18n/i18n.dart';
import 'package:xianyu_watch/src/ui/account/account_view.dart';
import 'package:xianyu_watch/src/ui/cloud/cloud_bind_page.dart';
import 'package:xianyu_watch/src/ui/common/watch_toast.dart';
import 'package:xianyu_watch/src/ui/online/plugin_manage_page.dart';
import 'package:xianyu_watch/src/ui/player/play_page_body.dart';
import 'package:xianyu_watch/src/ui/player/player_source.dart';
import 'package:xianyu_watch/src/ui/settings/settings_view.dart';

class _FakePlayerSource extends PlayerViewSource {
  _FakePlayerSource({this.hasTrackValue = true});

  final bool hasTrackValue;

  int toggleCalls = 0;
  int nextCalls = 0;
  int prevCalls = 0;
  int likeCalls = 0;
  double? lastSeek;
  double? lastVolume;
  int? lastMode;
  double? lastSpeed;

  @override
  bool get hasTrack => hasTrackValue;

  @override
  String? get title => hasTrack ? '测试歌曲' : null;

  @override
  String? get artist => hasTrack ? '测试歌手' : null;

  @override
  CoverRef get cover => const CoverRef();

  @override
  double get position => 12;

  @override
  double get duration => 180;

  @override
  bool get isPlaying => true;

  @override
  bool? get liked => false;

  @override
  bool get fromDaily => false;

  @override
  int get playMode => 0;

  @override
  double get volume => 0.7;

  @override
  double? get speed => 1.0;

  @override
  bool get supportsSoundEffects => false;

  @override
  void toggle() => toggleCalls++;

  @override
  void next() => nextCalls++;

  @override
  void prev() => prevCalls++;

  @override
  void seekTo(double secs) => lastSeek = secs;

  @override
  void like() => likeCalls++;

  @override
  Future<bool> dislike() async => true;

  @override
  void setVolume(double v) => lastVolume = v;

  @override
  void setMode(int m) => lastMode = m;

  @override
  void setSpeed(double s) => lastSpeed = s;
}

Future<void> _pumpWatchApp(
  WidgetTester tester,
  Widget home, {
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(200, 200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: home,
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          const EventChannel('flutter.wearable_rotary.channel').name,
          (message) async => null,
        );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    I18n.mode = I18nMode.zhCn;
  });

  group('watch toast', () {
    testWidgets('显示统一轻提示', (tester) async {
      var tapped = false;
      await _pumpWatchApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                tapped = true;
                showWatchToast(
                  context,
                  '已保存',
                  duration: const Duration(seconds: 1),
                );
              },
              child: const Text('触发'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('触发'));
      await tester.pump();
      expect(tapped, isTrue);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('已保存'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('无 ScaffoldMessenger 时安全忽略', (tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (context) {
              showWatchToast(context, '无宿主');
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('PlayPageBody', () {
    testWidgets('空状态显示默认文案', (tester) async {
      final src = _FakePlayerSource(hasTrackValue: false);
      await _pumpWatchApp(tester, PlayPageBody(sourceBuilder: () => src));
      await tester.pump();
      expect(find.text('未在播放'), findsOneWidget);
    });

    testWidgets('空态动作按钮可点击且不溢出', (tester) async {
      final src = _FakePlayerSource(hasTrackValue: false);
      var action = 0;
      await _pumpWatchApp(
        tester,
        PlayPageBody(
          sourceBuilder: () => src,
          emptyActionLabel: '去添加',
          onEmptyAction: () => action++,
        ),
      );
      await tester.pump();
      await tester.tap(find.text('去添加'));
      expect(action, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('有曲目时展示信息并把控制委托给数据源', (tester) async {
      final src = _FakePlayerSource();
      await _pumpWatchApp(tester, PlayPageBody(sourceBuilder: () => src));
      await tester.pump();
      expect(find.text('测试歌曲'), findsOneWidget);
      expect(find.text('测试歌手'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.skip_previous_rounded));
      await tester.pump();
      expect(src.prevCalls, 1);

      await tester.tap(find.byIcon(Icons.skip_next_rounded));
      await tester.pump();
      expect(src.nextCalls, 1);

      await tester.tap(find.byIcon(Icons.favorite_border_rounded).first);
      await tester.pump();
      expect(src.likeCalls, 1);
    });
  });

  group('SettingsView', () {
    testWidgets('首页展示全部分组并可进入播放子页', (tester) async {
      await _pumpWatchApp(tester, const SettingsView());
      await tester.pumpAndSettle();

      await tester.tap(find.text('播放'));
      await tester.pumpAndSettle();
      expect(find.text('保持屏幕常亮'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();

      final scrollable = find.byType(Scrollable).first;
      for (final label in const [
        '歌词',
        '本地库',
        '插件',
        '网盘',
        '外观设置',
        '备份',
        '日志',
        '语言',
        '关于',
      ]) {
        await tester.scrollUntilVisible(
          find.text(label),
          80,
          scrollable: scrollable,
        );
        expect(find.text(label), findsOneWidget, reason: '缺少设置入口 $label');
      }
    });
  });

  group('云盘与插件管理页', () {
    testWidgets('CloudBindPage 渲染网盘列表与绑定入口', (tester) async {
      await _pumpWatchApp(tester, const CloudBindPage());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('网盘'), findsOneWidget);
      expect(find.byType(Scaffold), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PluginManagePage 可正常渲染', (tester) async {
      await _pumpWatchApp(tester, const PluginManagePage());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('插件管理'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('账号页', () {
    testWidgets('未登录时展示登录入口而非崩溃', (tester) async {
      await _pumpWatchApp(tester, const AccountView());
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(Scaffold), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('设置状态持久化', () {
    test('并发写入串行落盘且功能页顺序可恢复', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.future);
      final notifier = container.read(settingsProvider.notifier);
      await Future.wait([
        notifier.setLanguage('en'),
        notifier.setVolume(0.4),
        notifier.setHubEntryOrder(const [
          'settings',
          'account',
          'search',
          'local',
          'playlists',
          'favorites',
          'toplist',
          'daily',
        ]),
      ]);
      final state = container.read(settingsProvider).valueOrNull!;
      expect(state.language, 'en');
      expect(state.volume, 0.4);
      expect(state.hubEntryOrder.first, 'settings');
      expect(normalizeHubEntryOrder(state.hubEntryOrder), state.hubEntryOrder);

      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      final restored = await container2.read(settingsProvider.future);
      expect(restored.language, 'en');
      expect(restored.volume, 0.4);
      expect(restored.hubEntryOrder, state.hubEntryOrder);
    });
  });

  group('播放数据源与圆屏兜底', () {
    test('默认非圆屏且 Fake source 控件状态独立', () {
      expect(WatchScreenShape.isRound, isFalse);
      final src = _FakePlayerSource()
        ..toggle()
        ..seekTo(3);
      expect(src.toggleCalls, 1);
      expect(src.lastSeek, 3);
    });
  });
}
