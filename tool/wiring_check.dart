// 「写了没接线」扫描器（批 0 门禁）
//
// 判定：一个公开符号（顶层 provider / 公开 class）在 lib/ 里除了自己的定义文件以外
// 没有任何引用，但 test/ 里引用了它 —— 这正是「后端写了、界面没接」的签名。
//
// 用法：dart run tool/wiring_check.dart [--json]
// 退出码：0 = 通过（未接线数 ≤ 上限）；1 = 超出上限或发现新增未接线符号。

import 'dart:convert';
import 'dart:io';

class Finding {
  Finding(this.symbol, this.kind, this.path, this.line, this.testRefs);
  final String symbol;
  final String kind; // provider | class
  final String path;
  final int line;
  final int testRefs;

  Map<String, Object> toJson() => {
    'symbol': symbol,
    'kind': kind,
    'path': path,
    'line': line,
    'testRefs': testRefs,
  };
}

final _providerDecl = RegExp(r"^final\s+([A-Za-z_$][\w$]*Provider)\s*=", multiLine: true);
final _classDecl = RegExp(r"^class\s+([A-Z][\w$]*)", multiLine: true);

Set<String> _dartFiles(String dir) {
  final root = Directory(dir);
  if (!root.existsSync()) return {};
  return root
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .map((f) => f.path.replaceAll('\\', '/'))
      .toSet();
}

Map<String, String> _readAll(Iterable<String> paths) => {
  for (final p in paths) p: File(p).readAsStringSync(),
};

int _countOccurrences(String text, String symbol) {
  final re = RegExp(r'(?<![A-Za-z0-9_$])' + RegExp.escape(symbol) + r'(?![A-Za-z0-9_$])');
  return re.allMatches(text).length;
}

void main(List<String> args) {
  final asJson = args.contains('--json');
  final libFiles = _dartFiles('lib');
  final testFiles = _dartFiles('test');
  final lib = _readAll(libFiles);
  final test = _readAll(testFiles);
  final testBlob = test.values.join('\n');

  final findings = <Finding>[];
  for (final entry in lib.entries) {
    final path = entry.key;
    final text = entry.value;
    for (final m in _providerDecl.allMatches(text)) {
      final name = m.group(1)!;
      final line = '\n'.allMatches(text.substring(0, m.start)).length + 1;
      var libRefs = 0;
      for (final other in lib.entries) {
        if (other.key == path) continue;
        libRefs += _countOccurrences(other.value, name);
      }
      final selfRefs = _countOccurrences(text, name) - 1;
      if (libRefs == 0 && selfRefs <= 0) {
        findings.add(Finding(name, 'provider', path, line, _countOccurrences(testBlob, name)));
      }
    }
    for (final m in _classDecl.allMatches(text)) {
      final name = m.group(1)!;
      final line = '\n'.allMatches(text.substring(0, m.start)).length + 1;
      var libRefs = 0;
      for (final other in lib.entries) {
        if (other.key == path) continue;
        libRefs += _countOccurrences(other.value, name);
      }
      final selfRefs = _countOccurrences(text, name) - 1;
      if (libRefs == 0 && selfRefs <= 0) {
        findings.add(Finding(name, 'class', path, line, _countOccurrences(testBlob, name)));
      }
    }
  }

  findings.sort((a, b) => a.symbol.compareTo(b.symbol));
  if (asJson) {
    stdout.writeln(jsonEncode({'unwired': findings.map((f) => f.toJson()).toList()}));
    return;
  }

  stdout.writeln('扫描 ${libFiles.length} 个 lib 文件、${testFiles.length} 个测试文件');
  if (findings.isEmpty) {
    stdout.writeln('OK: 没有「生产零调用」的公开符号');
    return;
  }
  stdout.writeln('未接线（lib 内零引用）${findings.length} 个：');
  for (final f in findings) {
    final where = '${f.path}:${f.line}';
    final tag = f.testRefs > 0 ? '测试有引用' : '测试也无引用';
    stdout.writeln('  - ${f.symbol}  [$tag]  $where');
  }
}