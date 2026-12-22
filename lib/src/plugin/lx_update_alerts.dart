import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'plugin_models.dart';
import 'plugin_provider.dart';

/// LX 插件自报更新事件流（源自引擎 load/call 结果）。
final lxUpdateAlertEventsProvider = StreamProvider<LxUpdateAlertPayload>((
  ref,
) async* {
  final engine = await ref.watch(pluginEngineProvider.future);
  yield* engine.lxUpdateAlertStream;
});

/// 待展示的自报更新队列（会话内按指纹去重，弹窗逐条消化）。
class LxUpdateAlertQueue extends StateNotifier<List<LxUpdateAlertPayload>> {
  LxUpdateAlertQueue() : super(const []);

  final Set<String> _seen = {};

  void enqueue(LxUpdateAlertPayload payload) {
    if (payload.pluginId.isEmpty || !_seen.add(payload.fingerprint)) return;
    state = [...state, payload];
  }

  void dismissHead() {
    if (state.isEmpty) return;
    state = state.sublist(1);
  }
}

final lxUpdateAlertQueueProvider =
    StateNotifierProvider<LxUpdateAlertQueue, List<LxUpdateAlertPayload>>((
      ref,
    ) {
      final queue = LxUpdateAlertQueue();
      ref.listen<AsyncValue<LxUpdateAlertPayload>>(
        lxUpdateAlertEventsProvider,
        (prev, next) {
          final payload = next.valueOrNull;
          if (payload != null) queue.enqueue(payload);
        },
      );
      return queue;
    });

/// LX 插件自报更新提示宿主：挂在 MaterialApp builder 顶层 Stack，
