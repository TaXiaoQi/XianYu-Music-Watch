import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 架构不变量（可执行规范）：防止审查修复项回归。
///
/// 扫描范围：`lib/src/` 下手写 Dart（排除生成绑定 `rust/` 与词典 `i18n/`）。
void main() {
  final files = <File>[
    for (final e in Directory('lib/src').listSync(recursive: true))
      if (e is File &&
          e.path.endsWith('.dart') &&
          !e.path.replaceAll('\\', '/').contains('/rust/') &&
          !e.path.replaceAll('\\', '/').contains('/i18n/'))
        e,
  ];

  String codeOnly(File f) {
    final out = <String>[];
    for (final line in f.readAsLinesSync()) {
      final t = line.trimLeft();
      if (t.startsWith('//')) continue; // 整行注释（含文档注释）
      out.add(line);
    }
    return out.join('\n');
  }

  String rel(File f) => f.path.replaceAll('\\', '/');

  test('lib/src 手写代码禁止裸 as 基础类型强转（统一走 json_parse 容错读取）', () {
    final re = RegExp(
      r'\bas\s+(String|int|double|num|bool|List|Map|dynamic)\b',
    );
    final hits = <String>[];
    for (final f in files) {
      if (f.path.endsWith('core/json_parse.dart')) {
        // 仅允许文件头文档注释中的反例说明
      }
      final text = codeOnly(f);
      for (final m in re.allMatches(text)) {
        final line = text.substring(0, m.start).split('\n').length;
        hits.add('${rel(f)}:$line: ${m.group(0)}');
      }
    }
    expect(hits, isEmpty, reason: '发现裸 as 强转:\n${hits.take(10).join('\n')}');
  });

  test('轻提示统一走 showWatchToast，禁止页面直接 showSnackBar', () {
    final hits = <String>[];
    for (final f in files) {
      if (rel(f).endsWith('ui/common/watch_toast.dart')) continue;
      final text = codeOnly(f);
      if (text.contains('showSnackBar')) hits.add(rel(f));
    }
    expect(hits, isEmpty, reason: '直接调用 showSnackBar: $hits');
  });

  test('lib 禁止同步文件 I/O 方法', () {
    final re = RegExp(
      r'\b(readAsStringSync|readAsBytesSync|writeAsStringSync|writeAsBytesSync|'
      r'existsSync|deleteSync|listSync|createSync|statSync|lastModifiedSync|'
      r'lengthSync)\b',
    );
    final hits = <String>[];
    for (final f in files) {
      final text = codeOnly(f);
      for (final m in re.allMatches(text)) {
        final line = text.substring(0, m.start).split('\n').length;
        hits.add('${rel(f)}:$line: ${m.group(0)}');
      }
    }
    expect(hits, isEmpty, reason: '同步文件 I/O:\n${hits.take(10).join('\n')}');
  });

  test('页面颜色统一取 theme_colors.dart 常量', () {
    final hits = <String>[];
    for (final f in files) {
      if (rel(f).endsWith('ui/common/theme_colors.dart')) continue;
      for (final line in codeOnly(f).split('\n')) {
        if (line.contains('Color(0x')) hits.add('${rel(f)}: $line');
      }
    }
    expect(hits, isEmpty);
  });

  test('UI 层不直接访问 *Store.instance', () {
    final re = RegExp(r'\w+Store\.instance\b');
    final hits = <String>[];
    for (final f in files) {
      if (!f.path.replaceAll('\\', '/').contains('/ui/')) continue;
      final text = codeOnly(f);
      for (final m in re.allMatches(text)) {
        hits.add('${rel(f)}: ${m.group(0)}');
      }
    }
    expect(hits, isEmpty);
  });

  test('兜底 catch (_) 必须有日志或原因注释（禁止静默吞错）', () {
    final hits = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (!RegExp(r'catch\s*\(\s*_\s*\)').hasMatch(lines[i])) continue;
        final block = lines
            .sublist(i, (i + 5).clamp(0, lines.length))
            .join(' ');
        if (!block.contains('//') && !block.contains('AppLog.')) {
          hits.add('${rel(f)}:${i + 1}');
        }
      }
    }
    expect(hits, isEmpty, reason: '静默 catch (_):\n${hits.take(10).join('\n')}');
  });

  test('lib/src 禁止 print/debugPrint 旁路（日志统一 AppLog）', () {
    final re = RegExp(r'(?<![\w.])(print|debugPrint)\s*\(');
    final hits = <String>[];
    for (final f in files) {
      if (rel(f).endsWith('core/application_logger.dart')) continue;
      final text = codeOnly(f);
      for (final m in re.allMatches(text)) {
        hits.add('${rel(f)}: ${m.group(0)}');
      }
    }
    expect(hits, isEmpty);
  });

  test('手写 Dart 文件不超过 800 行（i18n 词表除外）', () {
    final hits = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync().length;
      if (lines > 800) hits.add('${rel(f)}: $lines');
    }
    expect(hits, isEmpty, reason: '超 800 行:\n${hits.join('\n')}');
  });
}
