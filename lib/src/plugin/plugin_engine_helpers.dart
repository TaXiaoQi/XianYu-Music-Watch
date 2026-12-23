part of 'plugin_engine.dart';

/// 解密插件密文歌词（QQ QRC / 酷我 e-lrc，3DES+zlib hex）——调后端
/// decrypt_plugin_lyric（三端同一 Rust 实现，与原生歌词源内部解密同款）。
/// 失败/空结果返回 null。
Future<String?> decryptPluginLyricText(String hex) async {
  try {
    final out = await frb.decryptPluginLyric(
      encryptedHex: hex.replaceAll(RegExp(r'\s'), ''),
    );
    final s = out.trim();
    return s.isEmpty ? null : s;
  } catch (e) {
    AppLog.debug('plugin', '解密插件歌词失败: $e');
    return null;
  }
}

bool isSongLevelError(String message) {
  // 服务端下发规则优先（plugin_format_rules.songLevelErrorPatterns），内置留 fallback
  final rules = PluginEngine._formatRules?['songLevelErrorPatterns'];
  final patterns = <String>[];
  if (rules is List && rules.isNotEmpty) {
    for (final entry in rules) {
      if (entry is Map) {
        final p = entry['pattern']?.toString() ?? '';
        if (p.isNotEmpty) patterns.add(p);
      }
    }
  }
  return isPluginSongLevelError(
    message,
    patterns: patterns.isEmpty ? null : patterns,
  );
}

/// 音质不支持判定：Core error_patterns quality_unsupported 优先（失败回退
/// 共享内置式，与共享包插件引擎规则一致）。
bool isUnsupportedQualityError(String message) => matchPluginErrorPatterns(
  message,
  _PluginFormatRules._coreErrorPatterns('quality_unsupported'),
  pluginQualityUnsupportedPatternsFallback,
);
