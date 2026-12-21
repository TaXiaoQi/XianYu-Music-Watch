part of 'account_view.dart';

class _AvatarImage {
  static final Map<String, ImageProvider> _cache = {};
  static const int _maxCache = 4;

  static ImageProvider? of(String? avatar) {
    if (avatar == null || avatar.isEmpty) return null;
    final cached = _cache[avatar];
    if (cached != null) return cached;
    ImageProvider? provider;
    if (avatar.startsWith('data:image')) {
      final comma = avatar.indexOf(',');
      if (comma < 0) return null;
      try {
        provider = MemoryImage(base64Decode(avatar.substring(comma + 1)));
      } on FormatException catch (e) {
        AppLog.debug('account', '解析 base64 头像失败: $e');
        return null;
      }
    } else if (avatar.startsWith('http')) {
      provider = NetworkImage(avatar);
    } else {
      return null;
    }
    if (_cache.length >= _maxCache) _cache.remove(_cache.keys.first);
    _cache[avatar] = provider;
    return provider;
  }
}
