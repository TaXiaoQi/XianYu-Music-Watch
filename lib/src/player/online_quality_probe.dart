import '../plugin/plugin_engine.dart';

export 'package:xianyu_client_shared/online_quality_probe.dart'
    hide kQualityLadder;

/// 音质梯子 fallback 兜底在共享包；运行时以 Rust 下发的
/// [PluginEngine.qualityLadder] 为准（Rust 不可用时共享默认常量）。
List<String> get kQualityLadder => PluginEngine.qualityLadder;
