// 错误码封闭集交叉校验（批 0，D-009）
//
// 规则：代码里出现的错误码字面量，必须已在 docs/design/07-封闭集.md 登记；
// 未登记的数量受棘轮 maxUnregisteredCodes 限制，只许降不许升。
//
// 用法：dart run tool/code_catalog_check.dart [--json]
// 退出码：0 通过；1 未登记错误码超过上限。

import 'dart:convert';
import 'dart:io';

const _catalogPath = 'docs/design/07-封闭集.md';
const _allowPath = 'tool/code_catalog_allow.txt';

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

final _codeLiteral = RegExp(r"code:\s*'([A-Z][A-Z0-9_]{2,})'");
final _codeConstant = RegExp(r"code[A-Za-z]*\s*=\s*'([A-Z][A-Z0-9_]{2,})'");

int _maxUnregistered() {
  final f = File(_allowPath);
  if (!f.existsSync()) return 0;
  for (final raw in f.readAsLinesSync()) {
    final line = raw.replaceAll(RegExp(r'#.*$'), '').trim();
    if (line.startsWith('maxUnregisteredCodes')) {
      return int.tryParse(line.split(RegExp(r'\s+')).last) ?? 0;
    }
  }
  return 0;
}

void main(List<String> args) {
  final asJson = args.contains('--json');
  final catalog = File(_catalogPath);
  if (!catalog.existsSync()) {
    stderr.writeln('缺少错误码目录: $_catalogPath');
    exit(2);
  }
  final registered = RegExp(r'^\| `([A-Z][A-Z0-9_]+)` \|', multiLine: true)
      .allMatches(catalog.readAsStringSync())
      .map((m) => m.group(1)!)
      .toSet();

  final used = <String, String>{}; // code -> 首次出现位置
  for (final dir in ['lib', 'packages']) {
    for (final path in _dartFiles(dir)) {
      final text = File(path).readAsStringSync();
      for (final re in [_codeLiteral, _codeConstant]) {
        for (final m in re.allMatches(text)) {
          used.putIfAbsent(m.group(1)!, () => path);
        }
      }
    }
  }

  final missing = used.keys.where((c) => !registered.contains(c)).toList()..sort();
  final cap = _maxUnregistered();

  if (asJson) {
    stdout.writeln(jsonEncode({
      'registered': registered.length,
      'used': used.length,
      'unregistered': missing,
      'maxUnregisteredCodes': cap,
    }));
    exit(missing.length <= cap ? 0 : 1);
  }

  stdout.writeln('目录已登记 ${registered.length} 个；代码里用到 ${used.length} 个；未登记 ${missing.length} 个（上限 $cap）');
  for (final c in missing) {
    stdout.writeln('  - $c  ${used[c]}');
  }
  if (missing.length > cap) {
    stderr.writeln('FAIL 未登记错误码 ${missing.length} 超过上限 $cap（棘轮只许降）');
    exit(1);
  }
  stdout.writeln('OK: 未登记 ${missing.length} ≤ 上限 $cap');
}
