import '../../i18n/i18n.dart';

/// 在线音质档位显示名（设置页与播放页音质菜单共用同一套映射）。
String qualityLabel(String? q) {
  if (q == null || q.isEmpty) return 'HQ';
  switch (q) {
    case 'mgg':
      return 'MGG';
    case '128k':
      return '128K';
    case '192k':
      return '192K';
    case '320k':
      return '320K';
    case 'flac':
      return 'FLAC';
    case 'flac24bit':
      return 'FLAC24';
    case 'spatial':
      // 汽水(qs) 特有空间音频档
      return tr('空间音频');
    case 'hires':
      return 'Hi-Res';
    case 'vinyl':
      return tr('黑胶');
    case 'dolby':
      return tr('杜比');
    case 'dts':
      return 'DTS';
    case 'atmos':
      return 'Atmos';
    case 'atmos_plus':
      return 'Atmos+';
    case 'atmos_pro':
      return tr('全景声916');
    case 'master':
      return 'Master';
    default:
      return q.toUpperCase();
  }
}
