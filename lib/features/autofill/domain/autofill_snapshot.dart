import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart';
import 'package:vaultly_core/vaultly_core.dart';

/// iOS 自动填充共享索引中的一条身份元数据。
///
/// 只包含系统凭据身份库允许的 `(域名, 用户名)` 及展示用标题，
/// 不包含密码、TOTP、恢复码等秘密（见 ADR-006 §4.4 / D-015）。
class AutofillEntry {
  final String id;
  final String title;
  final String username;
  final String domain;
  final String password;

  const AutofillEntry({
    required this.id,
    required this.title,
    required this.username,
    required this.domain,
    required this.password,
  });
}

/// 一次同步给 iOS 扩展的快照：明文索引 + 加密密码负载。
class AutofillSnapshot {
  final String indexJson;
  final String payloadJson;

  const AutofillSnapshot({required this.indexJson, required this.payloadJson});
}

/// 从登录条目的 URL 提取用于自动填充匹配的域名。
///
/// 规则：去首尾空白、补全 `https://`、取 host、转小写、去尾部点与 `www.`；
/// 无有效域名（如空值、无点号的本地主机名）返回 null。
String? normalizeAutofillDomain(String? rawUrl) {
  var raw = rawUrl?.trim() ?? '';
  if (raw.isEmpty) return null;
  if (raw.startsWith('//')) raw = 'https:$raw';
  if (!raw.contains('://')) raw = 'https://$raw';

  final uri = Uri.tryParse(raw);
  if (uri == null) return null;

  var host = uri.host.toLowerCase();
  if (host.isEmpty) return null;
  while (host.endsWith('.')) {
    host = host.substring(0, host.length - 1);
  }
  if (host.startsWith('www.')) host = host.substring(4);
  if (host.isEmpty || !host.contains('.') || host.contains(' ')) return null;
  return host;
}

/// 从保险库活跃条目中筛选出可自动填充的登录账号。
///
/// 只保留有有效域名与当前密码的登录条目；历史密码不参与填充。
List<AutofillEntry> buildAutofillEntries(Iterable<VaultEntry> entries) {
  final result = <AutofillEntry>[];
  for (final entry in entries) {
    if (entry is! LoginEntry || entry.isDeleted) continue;
    final domain = normalizeAutofillDomain(entry.url);
    if (domain == null) continue;

    final password = entry.primaryPassword;
    if (password == null || password.secret.isEmpty) continue;

    final username = (entry.username?.trim().isNotEmpty ?? false)
        ? entry.username!.trim()
        : (entry.email?.trim() ?? '');
    final title = entry.title.trim().isEmpty ? domain : entry.title.trim();
    result.add(
      AutofillEntry(
        id: entry.id,
        title: title,
        username: username,
        domain: domain,
        password: password.secret,
      ),
    );
  }
  result.sort((a, b) {
    final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
  });
  return result;
}

/// 构建 iOS 自动填充快照。
///
/// - `indexJson`：明文元数据（id / title / username / domain）；
/// - `payloadJson`：用 [keyBytes] 做 AES-256-GCM 加密后的 `{version, nonce,
///   ciphertext, tag}` 信封，明文为 `{version, passwords: {entryId: password}}`。
///
/// [nonce] 仅供测试注入固定 12 字节随机数；生产由 `Random.secure()` 生成。
AutofillSnapshot buildAutofillSnapshot({
  required List<AutofillEntry> entries,
  required Uint8List keyBytes,
  Uint8List? nonce,
}) {
  if (keyBytes.length != 32) {
    throw ArgumentError.value(keyBytes.length, 'keyBytes', '必须为 32 字节');
  }
  final nonceBytes = nonce ?? _randomNonce();
  if (nonceBytes.length != 12) {
    throw ArgumentError.value(nonceBytes.length, 'nonce', '必须为 12 字节');
  }

  final indexJson = jsonEncode({
    'version': 1,
    'entries': [
      for (final e in entries)
        {
          'id': e.id,
          'title': e.title,
          'username': e.username,
          'domain': e.domain,
        },
    ],
  });

  final payloadPlain = jsonEncode({
    'version': 1,
    'passwords': {for (final e in entries) e.id: e.password},
  });
  final encrypter = Encrypter(AES(Key(keyBytes), mode: AESMode.gcm));
  final encrypted = encrypter.encrypt(payloadPlain, iv: IV(nonceBytes));
  final bytes = encrypted.bytes;
  if (bytes.length < 16) {
    throw StateError('AES-GCM 输出长度异常: ${bytes.length}');
  }
  // encrypt 包把 16 字节 GCM tag 追加在密文尾部；Swift CryptoKit 需要分开传。
  final ciphertext = bytes.sublist(0, bytes.length - 16);
  final tag = bytes.sublist(bytes.length - 16);
  final payloadJson = jsonEncode({
    'version': 1,
    'nonce': base64Encode(nonceBytes),
    'ciphertext': base64Encode(ciphertext),
    'tag': base64Encode(tag),
  });

  return AutofillSnapshot(indexJson: indexJson, payloadJson: payloadJson);
}

Uint8List _randomNonce() {
  final random = Random.secure();
  return Uint8List.fromList(List<int>.generate(12, (_) => random.nextInt(256)));
}
