part of 'plugin_engine.dart';

/// 是否为未解密的加密歌词密文（与移动端 pluginLyricLooksEncrypted 判据一致）：
/// Baka 系插件 crypt:1 时返回 QRC/e-lrc 的 3DES+zlib 包 hex 密文，不能当歌词
/// 展示。判据：剥空白后几乎全为十六进制字符且无 [mm:ss 时间戳——真实歌词
/// （LRC/QRC/YRC/lys）必然带时间戳。
bool pluginLyricLooksEncrypted(String text) {
  final t = text.replaceAll(RegExp(r'\s'), '');
  if (t.length < 48) return false;
  final nonHex = t.replaceAll(RegExp(r'[0-9A-Fa-f]'), '').length;
  return nonHex <= t.length * 0.05 &&
      !RegExp(r'\[\d{1,3}:\d{2}').hasMatch(text);
}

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

/// 插件引擎异常基类。
class PluginEngineException implements Exception {
  final String message;
  PluginEngineException(this.message);

  @override
  String toString() => message;
}

/// LX 歌曲级错误（音质不可用等）。
class LxSongLevelError extends PluginEngineException {
  LxSongLevelError(super.message);
}

bool isSongLevelError(String message) {
  // 服务端下发规则优先（plugin_format_rules.songLevelErrorPatterns），内置留 fallback
  const builtinPatterns = [
    r'歌曲不存在',
    r'歌曲已下架',
    r'已?下架',
    r'版权.{0,4}(限制|保护|原因)',
    r'需要?登录',
    r'地区限制',
    r'需要?\s*(VIP|会员|付费)',
    r'VIP歌曲',
    r'会员歌曲',
    r'付费歌曲',
    r'无版权',
    r'暂无版权',
  ];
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
  final effective = patterns.isNotEmpty ? patterns : builtinPatterns;
  for (final pattern in effective) {
    if (RegExp(pattern, caseSensitive: false).hasMatch(message)) return true;
  }
  return false;
}

/// 音质不支持判定：Core error_patterns quality_unsupported 优先（失败回退
/// 内置式，两份逐字一致），匹配逻辑与原内联 RegExp 等价。
const List<String> builtinQualityUnsupportedPatterns = [
  r'不支持.*音质',
  r'音质.*不支持',
  r'quality.*not\s+support',
  r'not\s+support.*quality',
];

bool isUnsupportedQualityError(String message) {
  final patterns = PluginEngine._errorPatternsWithFallback(
    'quality_unsupported',
    builtinQualityUnsupportedPatterns,
  );
  for (final pattern in patterns) {
    if (RegExp(pattern, caseSensitive: false).hasMatch(message)) return true;
  }
  return false;
}
