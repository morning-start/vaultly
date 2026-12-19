// 「写了没接线」门禁（批 0）
//
// 判定：公开符号（顶层 provider / 公开 class）在 lib/ 内除定义文件外零引用，
// 且定义文件内也没有第二次出现 —— 这正是「后端写了、界面没接」的签名。
//
// 分类来自 tool/wiring_allowlist.txt：
//   keep  <symbol>   合法未接线（测试设施 / 平台入口），不计数
//   todo  <symbol>   真债，计入棘轮
//   maxUnwired <n>   棘轮上限，只降不升
// 未登记的发现一律视为新增债务 → 失败。
//
// 用法：dart run tool/wiring_check.dart [--json]
// 退出码：0 通过；1 超出棘轮或出现未登记符号。

import 'dart:convert';
import 'dart:io';

class Finding {
  Finding(this.symbol, this.kind, this.path, this.line, this.testRefs);
  final String symbol;
  final String kind;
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

class Allowlist {
  final keep = <String>{};
  final todo = <String>{};
  int maxUnwired = 0;

  static Allowlist load(String path) {
    final list = Allowlist();
    final file = File(path);
    if (!file.existsSync()) {
      stderr.writeln('缺少允许清单: $path');
      exit(2);
    }
    for (final raw in file.readAsLinesSync()) {
      final line = raw.replaceAll(RegExp(r'#.*$'), '').trim();
      if (line.isEmpty) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length != 2) continue;
      switch (parts[0]) {
        case 'keep':
          list.keep.add(parts[1]);
        case 'todo':
          list.todo.add(parts[1]);
        case 'maxUnwired':
          list.maxUnwired = int.parse(parts[1]);
      }
    }
    return list;
  }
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
  final allow = Allowlist.load('tool/wiring_allowlist.txt');

  final findings = <Finding>[];
  for (final entry in lib.entries) {
    final path = entry.key;
    final text = entry.value;
    void consider(RegExp re, String kind) {
      for (final m in re.allMatches(text)) {
        final name = m.group(1)!;
        final line = '\n'.allMatches(text.substring(0, m.start)).length + 1;
        final selfRefs = _countOccurrences(text, name) - 1;
        if (selfRefs > 0) continue;
        var libRefs = 0;
        for (final other in lib.entries) {
          if (other.key == path) continue;
          libRefs += _countOccurrences(other.value, name);
        }
        if (libRefs > 0) continue;
        findings.add(Finding(name, kind, path, line, _countOccurrences(testBlob, name)));
      }
    }

    consider(_providerDecl, 'provider');
    consider(_classDecl, 'class');
  }

  findings.sort((a, b) => a.symbol.compareTo(b.symbol));
  final unknown = findings
      .where((f) => !allow.keep.contains(f.symbol) && !allow.todo.contains(f.symbol))
      .toList();
  final todoHits = findings
      .where((f) => allow.todo.contains(f.symbol))
      .toList();
  final stale = allow.todo
      .where((s) => findings.every((f) => f.symbol != s))
      .toList();

  if (asJson) {
    stdout.writeln(jsonEncode({
      'scanned': {'lib': libFiles.length, 'test': testFiles.length},
      'unwired': findings.map((f) => f.toJson()).toList(),
      'todo': todoHits.map((f) => f.symbol).toList(),
      'unknown': unknown.map((f) => f.toJson()).toList(),
      'maxUnwired': allow.maxUnwired,
    }));
    exit(unknown.isEmpty && todoHits.length <= allow.maxUnwired ? 0 : 1);
  }

  stdout.writeln('扫描 ${libFiles.length} 个 lib 文件、${testFiles.length} 个测试文件');
  stdout.writeln('未接线 ${findings.length} 个（keep ${findings.length - todoHits.length - unknown.length} / todo ${todoHits.length} / 上限 ${allow.maxUnwired}）');
  for (final f in findings) {
    final tag = f.testRefs > 0 ? '测试有引用' : '测试也无引用';
    stdout.writeln('  - ${f.symbol}  [$tag]  ${f.path}:${f.line}');
  }

  var failed = false;
  for (final f in unknown) {
    stderr.writeln('FAIL 未登记的未接线符号: ${f.symbol}  ${f.path}:${f.line}');
    failed = true;
  }
  if (todoHits.length > allow.maxUnwired) {
    stderr.writeln('FAIL todo ${todoHits.length} 超过棘轮上限 ${allow.maxUnwired}（上限只许降不许升）');
    failed = true;
  }
  for (final s in stale) {
    stdout.writeln('提示: 清单里的 $s 已经接线或不存在，可以从 todo 删掉（棘轮可以再降一档）');
  }

  if (failed) exit(1);
  stdout.writeln('OK: 未接线 ${todoHits.length} ≤ 上限 ${allow.maxUnwired}，且没有未登记符号');
}
