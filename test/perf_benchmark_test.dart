import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xianyu_watch/src/core/screen_shape.dart';
import 'package:xianyu_watch/src/link/link_provider.dart';
import 'package:xianyu_watch/src/lyrics/lyric_model.dart';
import 'package:xianyu_watch/src/ui/common/stepped_list.dart';
import 'package:xianyu_watch/src/ui/controller/watch_controller_page.dart';
import 'package:xianyu_watch/src/ui/player/lyrics_view.dart';
import 'package:xianyu_watch/src/ui/player/play_page_body.dart';
import 'package:xianyu_watch/src/ui/player/player_source.dart';

const String _tag = String.fromEnvironment('PERF_TAG', defaultValue: 'run');

class _FakeSource extends PlayerViewSource {
  _FakeSource();

  @override
  bool get hasTrack => true;
  @override
  String? get title => '一首非常非常长的测试歌曲标题用于触发走马灯滚动动画效果';
  @override
  String? get artist => '歌手名字同样很长很长很长很长保证第二行也进入走马灯';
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
  void toggle() {}
  @override
  void next() {}
  @override
  void prev() {}
  @override
  void seekTo(double secs) {}
  @override
  void like() {}
  @override
  Future<bool> dislike() async => true;
  @override
  void setVolume(double v) {}
  @override
  void setMode(int m) {}
  @override
  void setSpeed(double s) {}
}

class _TestLinkController extends LinkController {
  void emit(LinkState next) => state = next;
}

Future<void> _setupView(WidgetTester tester) async {
  tester.view.physicalSize = const Size(200, 200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler(
        const EventChannel('flutter.wearable_rotary.channel').name,
        (message) async => null,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final results = <String, Object>{'tag': _tag};

  tearDownAll(() async {
    results['time'] = DateTime.now().toIso8601String();
    final file = File('build/perf_results_$_tag.json');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(results));
    debugPrint('PERF_RESULTS_WRITTEN=${file.path}');
  });

  testWidgets('bench1: SteppedListView 圆屏滚动重建与帧耗时', (tester) async {
    await _setupView(tester);
    WatchScreenShape.isRound = true;
    addTearDown(() => WatchScreenShape.isRound = false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SteppedListView(
            itemCount: 400,
            itemBuilder: (context, i) => SteppedTile(title: '第 $i 行歌曲'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final list = tester.widget<ListView>(find.byType(ListView));
    final ctrl = list.controller!;
    final roundsMs = <double>[];
    var totalRebuilds = 0;
    for (var r = 0; r < 3; r++) {
      ctrl.jumpTo(0);
      await tester.pumpAndSettle();
      final sw = Stopwatch()..start();
      var rebuilds = 0;
      debugOnRebuildDirtyWidget = (e, once) => rebuilds++;
      for (var s = 1; s <= 80; s++) {
        ctrl.jumpTo(s * 40.0 + r);
        await tester.pump(const Duration(milliseconds: 16));
      }
      debugOnRebuildDirtyWidget = null;
      sw.stop();
      roundsMs.add(sw.elapsedMicroseconds / 1000.0);
      totalRebuilds = rebuilds;
    }
    roundsMs.sort();
    final medianMs = roundsMs[1];
    results['list_scroll_rebuilds_80steps'] = totalRebuilds;
    results['list_scroll_rebuilds_per_step'] = totalRebuilds / 80;
    results['list_scroll_ms_80steps_median'] = medianMs;
    results['list_scroll_ms_per_step'] = medianMs / 80;
    debugPrint('LIST_BENCH $medianMs ms, $totalRebuilds rebuilds');
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('bench2: 播放页走马灯动画每帧重建与耗时', (tester) async {
    await _setupView(tester);
    WatchScreenShape.isRound = false;
    await tester.pumpWidget(
      const MaterialApp(home: PlayPageBody(sourceBuilder: _FakeSource.new)),
    );
    await tester.pump(const Duration(milliseconds: 1600));

    final roundsMs = <double>[];
    var rebuilds = 0;
    for (var r = 0; r < 3; r++) {
      var count = 0;
      final sw = Stopwatch()..start();
      debugOnRebuildDirtyWidget = (e, once) => count++;
      for (var f = 0; f < 120; f++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      debugOnRebuildDirtyWidget = null;
      sw.stop();
      roundsMs.add(sw.elapsedMicroseconds / 1000.0);
      rebuilds = count;
    }
    roundsMs.sort();
    results['marquee_rebuilds_120frames'] = rebuilds;
    results['marquee_ms_120frames_median'] = roundsMs[1];
    results['marquee_ms_per_frame'] = roundsMs[1] / 120;
    debugPrint('MARQUEE_BENCH ${roundsMs[1]} ms, $rebuilds rebuilds');
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('bench3a: 普通 LRC 播放期 ticker 唤醒与重建', (tester) async {
    await _setupView(tester);
    final lines = [
      for (var i = 0; i < 120; i++)
        LyricLine(timeMs: i * 1000, text: '第 $i 行普通歌词文本'),
    ];
    var pos = 10.0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              _stateTick = () => setState(() {});
              return LyricsView(lines: lines, position: pos, isPlaying: true);
            },
          ),
        ),
      ),
    );
    await tester.pump();
    var minTransient = 1 << 30;
    var maxTransient = 0;
    final sw = Stopwatch()..start();
    var rebuilds = 0;
    debugOnRebuildDirtyWidget = (e, once) => rebuilds++;
    for (var f = 0; f < 480; f++) {
      if (f % 15 == 0) {
        pos += 0.25;
        _stateTick!();
      }
      await tester.pump(const Duration(milliseconds: 16));
      final tc = WidgetsBinding.instance.transientCallbackCount;
      if (tc < minTransient) minTransient = tc;
      if (tc > maxTransient) maxTransient = tc;
    }
    debugOnRebuildDirtyWidget = null;
    sw.stop();
    results['plain_lyric_transient_min'] = minTransient;
    results['plain_lyric_transient_max'] = maxTransient;
    results['plain_lyric_rebuilds_480f'] = rebuilds;
    results['plain_lyric_ms_480f'] = sw.elapsedMicroseconds / 1000.0;
    debugPrint(
      'PLAIN_LYRIC transient=$minTransient..$maxTransient '
      'rebuilds=$rebuilds ms=${sw.elapsedMilliseconds}',
    );
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('bench3b: 逐字歌词高亮 60fps 驱动重建', (tester) async {
    await _setupView(tester);
    final lines = [
      for (var i = 0; i < 40; i++)
        LyricLine(
          timeMs: i * 4000,
          text: '逐字歌词测试行第$i',
          words: [
            for (var w = 0; w < 8; w++)
              LyricWord(
                text: '字$w',
                start: i * 4.0 + w * 0.4,
                end: i * 4.0 + (w + 1) * 0.4,
              ),
          ],
        ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: LyricsView(lines: lines, position: 40.5, isPlaying: true),
        ),
      ),
    );
    await tester.pump();
    final roundsMs = <double>[];
    var rebuilds = 0;
    for (var r = 0; r < 3; r++) {
      var count = 0;
      final sw = Stopwatch()..start();
      debugOnRebuildDirtyWidget = (e, once) => count++;
      for (var f = 0; f < 200; f++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      debugOnRebuildDirtyWidget = null;
      sw.stop();
      roundsMs.add(sw.elapsedMicroseconds / 1000.0);
      rebuilds = count;
    }
    roundsMs.sort();
    results['karaoke_rebuilds_200f'] = rebuilds;
    results['karaoke_ms_200f_median'] = roundsMs[1];
    debugPrint('KARAOKE_BENCH ${roundsMs[1]} ms, $rebuilds rebuilds');
  }, timeout: const Timeout(Duration(minutes: 3)));

  testWidgets('bench4: 联动播放位置刷新对外壳与首页重建隔离', (tester) async {
    await _setupView(tester);
    final ctrl = _TestLinkController()
      ..emit(
        const LinkState(
          phase: LinkPhase.connected,
          isPlaying: true,
          position: 10,
          now: LinkNowPlaying(
            id: 'song-1',
            title: '测试联动曲',
            artist: '歌手',
            album: '专辑',
            duration: 200,
          ),
        ),
      );
    var frontBuilds = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [linkControllerProvider.overrideWith((ref) => ctrl)],
        child: MaterialApp(
          home: WatchControllerPage(
            frontBuilder: ({required isCurrent}) {
              frontBuilds++;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    frontBuilds = 0;
    var totalRebuilds = 0;
    debugOnRebuildDirtyWidget = (e, once) => totalRebuilds++;
    final sw = Stopwatch()..start();
    for (var i = 1; i <= 30; i++) {
      ctrl.emit(ctrl.state.copyWith(position: 10.0 + i));
      await tester.pump();
    }
    sw.stop();
    debugOnRebuildDirtyWidget = null;
    results['link_front_rebuilds_30ticks'] = frontBuilds;
    results['link_page_rebuilds_30ticks'] = totalRebuilds;
    results['link_30ticks_ms'] = sw.elapsedMicroseconds / 1000.0;
    debugPrint(
      'LINK_BENCH front=$frontBuilds total=$totalRebuilds '
      'ms=${sw.elapsedMilliseconds}',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('bench6: 播放页封面解码尺寸约束检查', (tester) async {
    await _setupView(tester);
    final src = _CoverSource();
    await tester.pumpWidget(
      MaterialApp(home: PlayPageBody(sourceBuilder: () => src)),
    );
    await tester.pump();
    final img = tester.widget<Image>(find.byType(Image).first);
    final provider = img.image;
    final cacheW = provider is ResizeImage ? (provider.width ?? -1) : -1;
    results['cover_image_provider_type'] = provider.runtimeType.toString();
    results['cover_image_cache_width'] = cacheW;
    debugPrint(
      'COVER_WIDGET provider=${provider.runtimeType} cacheWidth=$cacheW',
    );
  });

  test('bench7: 启动探测与模式读取串行 vs 并行（模拟30ms通道延迟）', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('xianyu/screen_shape'), (
          call,
        ) async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return true;
        });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/shared_preferences'),
          (call) async {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            return <String, Object>{'appMode': 'link'};
          },
        );
    const prefsChannel = MethodChannel('plugins.flutter.io/shared_preferences');
    final serialMs = <double>[];
    final parallelMs = <double>[];
    for (var i = 0; i < 5; i++) {
      var sw = Stopwatch()..start();
      await WatchScreenShape.probe();
      await prefsChannel.invokeMethod<dynamic>('getAll');
      sw.stop();
      serialMs.add(sw.elapsedMicroseconds / 1000.0);

      sw = Stopwatch()..start();
      await Future.wait<Object?>([
        WatchScreenShape.probe().then<Object?>((_) => null),
        prefsChannel.invokeMethod<dynamic>('getAll'),
      ]);
      sw.stop();
      parallelMs.add(sw.elapsedMicroseconds / 1000.0);
    }
    serialMs.sort();
    parallelMs.sort();
    results['startup_serial_ms_median'] = serialMs[2];
    results['startup_parallel_ms_median'] = parallelMs[2];
    debugPrint(
      'STARTUP_BENCH serial=${serialMs[2]}ms '
      'parallel=${parallelMs[2]}ms',
    );
  });

  test('bench5: 1200x1200 封面解码像素与内存对比', () async {
    // 绘制随机色块纹理 PNG（模拟真实照片封面的高频细节）
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final p = Paint();
    var seed = 1234567;
    for (var y = 0; y < 120; y++) {
      for (var x = 0; x < 120; x++) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        p.color = Color(0xFF000000 | (seed & 0xffffff));
        canvas.drawRect(Rect.fromLTWH(x * 10.0, y * 10.0, 10, 10), p);
      }
    }
    final pic = recorder.endRecording();
    final img = await pic.toImage(1200, 1200);
    final pngData = await img.toByteData(format: ui.ImageByteFormat.png);
    final bytes = pngData!.buffer.asUint8List();
    img.dispose();
    pic.dispose();

    double fullMs = 0;
    double thumbMs = 0;
    for (var i = 0; i < 5; i++) {
      var sw = Stopwatch()..start();
      var codec = await ui.instantiateImageCodec(bytes);
      var frame = await codec.getNextFrame();
      sw.stop();
      fullMs += sw.elapsedMicroseconds / 1000.0;
      results['cover_full_px'] = frame.image.width * frame.image.height;
      frame.image.dispose();
      codec.dispose();

      sw = Stopwatch()..start();
      codec = await ui.instantiateImageCodec(bytes, targetWidth: 160);
      frame = await codec.getNextFrame();
      sw.stop();
      thumbMs += sw.elapsedMicroseconds / 1000.0;
      results['cover_thumb_px'] = frame.image.width * frame.image.height;
      results['cover_thumb_dim'] = frame.image.width;
      frame.image.dispose();
      codec.dispose();
    }
    results['cover_full_decode_ms_avg5'] = fullMs / 5;
    results['cover_thumb_decode_ms_avg5'] = thumbMs / 5;
    results['cover_full_rgba_bytes'] = (results['cover_full_px'] as int) * 4;
    results['cover_thumb_rgba_bytes'] = (results['cover_thumb_px'] as int) * 4;
    debugPrint('COVER_BENCH full=${fullMs / 5}ms thumb=${thumbMs / 5}ms');
  });
}

void Function()? _stateTick;

class _CoverSource extends _FakeSource {
  @override
  CoverRef get cover => const CoverRef(filePath: 'build/nonexistent_cover.jpg');
}
