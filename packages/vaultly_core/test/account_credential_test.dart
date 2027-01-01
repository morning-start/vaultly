import 'dart:convert';

import 'package:test/test.dart';
import 'package:vaultly_core/vaultly_core.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);

  AccountCredential credential({
    String id = 'c1',
    CredentialKind kind = CredentialKind.password,
    String label = '当前密码',
    String secret = 'P@ss!',
    bool isPrimary = true,
    DateTime? archivedAt,
    int? totpDigits,
    int? totpPeriod,
    String? totpAlgorithm,
    List<String> usedRecoveryCodes = const [],
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: label,
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    totpDigits: totpDigits,
    totpPeriod: totpPeriod,
    totpAlgorithm: totpAlgorithm,
    usedRecoveryCodes: usedRecoveryCodes,
    createdAt: t0,
    updatedAt: t0,
  );

  LoginEntry login({List<AccountCredential> credentials = const []}) =>
      LoginEntry(
        id: 'acc-1',
        title: 'GitHub',
        createdAt: t0,
        updatedAt: t0,
        username: 'alice',
        credentials: credentials,
      );

  group('AccountCredential 序列化', () {
    test('toJson/fromJson 往返保留全部字段', () {
      final c = credential(
        kind: CredentialKind.totp,
        label: '主验证器',
        secret: 'JBSWY3DPEHPK3PXP',
        totpDigits: 8,
        totpPeriod: 60,
        totpAlgorithm: 'sha256',
      );

      final restored = AccountCredential.fromJson(c.toJson());

      expect(restored, c);
      expect(restored.effectiveTotpDigits, 8);
      expect(restored.effectiveTotpPeriod, 60);
      expect(restored.effectiveTotpAlgorithm, 'sha256');
    });

    test('缺省 TOTP 参数回退 6/30/sha1', () {
      final c = credential(kind: CredentialKind.totp, isPrimary: true);
      expect(c.effectiveTotpDigits, 6);
      expect(c.effectiveTotpPeriod, 30);
      expect(c.effectiveTotpAlgorithm, 'sha1');
    });

    test('恢复码已使用标记往返保留，缺省不写字段', () {
      final c = credential(
        id: 'r1',
        kind: CredentialKind.recoveryCodes,
        label: '恢复码',
        secret: 'AAAA-BBBB\nCCCC-DDDD',
        isPrimary: false,
        usedRecoveryCodes: ['AAAA-BBBB'],
      );

      final restored = AccountCredential.fromJson(c.toJson());

      expect(restored, c);
      expect(restored.usedRecoveryCodes, ['AAAA-BBBB']);
      expect(restored.recoveryCodeLines, ['AAAA-BBBB', 'CCCC-DDDD']);
      expect(restored.isRecoveryCodeUsed('CCCC-DDDD'), isFalse);

      final plain = credential(
        kind: CredentialKind.recoveryCodes,
        isPrimary: false,
      );
      expect(plain.toJson().containsKey('usedRecoveryCodes'), isFalse);
      expect(plain.usedRecoveryCodes, isEmpty);
    });
  });

  group('LoginEntry.credentials', () {
    test('toJson/fromJson 往返保留多条附庸', () {
      final entry = login(
        credentials: [
          credential(),
          credential(
            id: 't1',
            kind: CredentialKind.totp,
            label: '主验证器',
            secret: 'JBSWY3DPEHPK3PXP',
          ),
          credential(
            id: 'r1',
            kind: CredentialKind.recoveryCodes,
            label: '恢复码',
            secret: 'AAAA-BBBB\nCCCC-DDDD',
            isPrimary: false,
          ),
        ],
      );

      final json = entry.toJson();
      final restored = LoginEntry.fromJson(json);

      expect(restored.credentials, hasLength(3));
      expect(restored.credentials[1].secret, 'JBSWY3DPEHPK3PXP');
      expect(restored.credentials[2].kind, CredentialKind.recoveryCodes);
    });

    test('fromJson 接受解密层给出的 JSON 字符串', () {
      final entry = login(credentials: [credential()]);
      final json = entry.toJson();
      json['credentials'] = jsonEncode(
        entry.credentials.map((c) => c.toJson()).toList(),
      );

      final restored = LoginEntry.fromJson(json);
      expect(restored.credentials.single.secret, 'P@ss!');
    });

    test('旧 v2 JSON（password/totpSecret 标量）读取时抬升为附庸', () {
      final legacyJson = {
        'id': 'acc-1',
        'title': 'GitHub',
        'createdAt': t0.toIso8601String(),
        'updatedAt': t0.toIso8601String(),
        'type': 'login',
        'username': 'alice',
        'password': 'P@ss!',
        'totpSecret': 'JBSWY3DPEHPK3PXP',
      };

      final restored = LoginEntry.fromJson(legacyJson);

      expect(restored.credentials, hasLength(2));
      final pw = restored.credentials.firstWhere(
        (c) => c.kind == CredentialKind.password,
      );
      expect(pw.secret, 'P@ss!');
      expect(pw.isPrimary, isTrue);
      final totp = restored.credentials.firstWhere(
        (c) => c.kind == CredentialKind.totp,
      );
      expect(totp.secret, 'JBSWY3DPEHPK3PXP');
      expect(totp.isPrimary, isTrue);
    });
  });

  group('LoginEncryptionStrategy 加密附庸', () {
    final key = CryptoService.generateKey();

    test('持久化 JSON 不含明文 credentials，只有 credentialsEncrypted', () {
      final entry = login(credentials: [credential()]);

      final encrypted = const LoginEncryptionStrategy().encryptFields(
        entry,
        key,
      );

      expect(encrypted.containsKey('credentials'), isFalse);
      expect(encrypted.containsKey('credentialsEncrypted'), isTrue);
      expect(encrypted['credentialsEncrypted'], isA<Map<String, dynamic>>());
    });

    test('加密 → 解密 → fromJson 恢复附庸', () {
      final entry = login(credentials: [credential()]);
      const strategy = LoginEncryptionStrategy();

      final persisted = strategy.encryptFields(entry, key);
      final data = Map<String, dynamic>.from(persisted);
      strategy.decryptFields(data, key);
      final restored = LoginEntry.fromJson(data);

      expect(restored.credentials.single.secret, 'P@ss!');
    });
  });
}
