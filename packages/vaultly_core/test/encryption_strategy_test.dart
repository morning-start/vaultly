import 'package:test/test.dart';
import 'package:vaultly_core/vaultly_core.dart';

void main() {
  group('FieldBasedEncryptionStrategy 加密往返', () {
    final key = CryptoService.generateKey();
    final t0 = DateTime(2026);

    AccountCredential cred(
      String id,
      CredentialKind kind,
      String secret, {
      bool isPrimary = true,
    }) => AccountCredential(
      id: id,
      kind: kind,
      label: id,
      secret: secret,
      isPrimary: isPrimary,
      createdAt: t0,
      updatedAt: t0,
    );

    LoginEntry login({List<AccountCredential>? credentials}) => LoginEntry(
      id: 'test-id',
      title: '测试账号',
      createdAt: t0,
      updatedAt: t0,
      username: 'alice',
      email: 'alice@example.com',
      notes: 'secret note',
      credentials:
          credentials ??
          [
            cred('p1', CredentialKind.password, 'SuperSecret123!'),
            cred('t1', CredentialKind.totp, 'JBSWY3DPEHPK3PXP'),
          ],
    );

    test('加密后 JSON 不得包含明文密码 / TOTP / credentials', () {
      final encrypted = const LoginEncryptionStrategy().encryptFields(
        login(),
        key,
      );

      expect(encrypted.containsKey('credentials'), isFalse);
      expect(encrypted.containsKey('password'), isFalse);
      expect(encrypted.containsKey('totpSecret'), isFalse);
      expect(encrypted.containsKey('notes'), isFalse);
      expect(encrypted.containsKey('username'), isFalse);
      expect(encrypted.containsKey('email'), isFalse);
      expect(encrypted.containsKey('credentialsEncrypted'), isTrue);
      expect(encrypted.containsKey('notesEncrypted'), isTrue);
      expect(encrypted.containsKey('usernameEncrypted'), isTrue);
      expect(encrypted.containsKey('emailEncrypted'), isTrue);
    });

    test('解密后能恢复附庸（完整持久化往返）', () {
      const strategy = LoginEncryptionStrategy();
      final persisted = strategy.encryptFields(login(), key);
      final decryptedJson = Map<String, dynamic>.from(persisted);
      strategy.decryptFields(decryptedJson, key);
      final decrypted = LoginEntry.fromJson(decryptedJson);

      expect(decrypted.primaryPassword?.secret, 'SuperSecret123!');
      expect(decrypted.primaryTotp?.secret, 'JBSWY3DPEHPK3PXP');
    });

    test('旧 v2 密文字段可解密并抬升为附庸', () {
      const strategy = LoginEncryptionStrategy();
      final legacyJson = <String, dynamic>{
        'id': 'legacy',
        'title': '旧账号',
        'createdAt': t0.toIso8601String(),
        'updatedAt': t0.toIso8601String(),
        'type': 'login',
        'passwordEncrypted': CryptoService.encrypt(
          'LegacyP@ss!',
          key,
        ).toJson(),
        'totpSecretEncrypted': CryptoService.encrypt(
          'JBSWY3DPEHPK3PXP',
          key,
        ).toJson(),
      };

      strategy.decryptFields(legacyJson, key);
      final entry = LoginEntry.fromJson(legacyJson);

      expect(entry.primaryPassword?.secret, 'LegacyP@ss!');
      expect(entry.primaryTotp?.secret, 'JBSWY3DPEHPK3PXP');
    });

    test('错误密钥解密应抛出异常', () {
      const strategy = LoginEncryptionStrategy();
      final persisted = strategy.encryptFields(login(), key);
      final wrongKey = CryptoService.generateKey();

      expect(
        () => strategy.decryptFields(persisted, wrongKey),
        throwsA(isA<Exception>()),
      );
    });

    test('旧格式（明文与密文并存）数据解密时以密文为准', () {
      final strategy = const LoginEncryptionStrategy();
      final persisted = strategy.encryptFields(
        login(
          credentials: [
            cred('p1', CredentialKind.password, 'SuperSecret123!'),
          ],
        ),
        key,
      );
      persisted['credentials'] = '[{"id":"fake"}]';

      strategy.decryptFields(persisted, key);
      final decrypted = LoginEntry.fromJson(persisted);

      expect(decrypted.primaryPassword?.secret, 'SuperSecret123!');
    });

    test('银行卡加密后 JSON 不得包含明文卡号与 CVV', () {
      final entry = BankCardEntry(
        id: 'card-id',
        title: '测试银行卡',
        createdAt: t0,
        updatedAt: t0,
        cardNumber: '6222 0000 1234 5678',
        cvv: '123',
      );
      final encrypted = const BankCardEncryptionStrategy().encryptFields(
        entry,
        key,
      );
      expect(encrypted.containsKey('cardNumber'), isFalse);
      expect(encrypted.containsKey('cvv'), isFalse);
      expect(encrypted.containsKey('cardNumberEncrypted'), isTrue);
      expect(encrypted.containsKey('cvvEncrypted'), isTrue);
    });

    test('银行卡完整往返后恢复原始卡号', () {
      final entry = BankCardEntry(
        id: 'card-id',
        title: '测试银行卡',
        createdAt: t0,
        updatedAt: t0,
        cardNumber: '6222 0000 1234 5678',
        cvv: '123',
      );
      const strategy = BankCardEncryptionStrategy();
      final persistedJson = strategy.encryptFields(entry, key);
      final decryptedJson = Map<String, dynamic>.from(persistedJson);
      strategy.decryptFields(decryptedJson, key);
      final decrypted = BankCardEntry.fromJson(decryptedJson);
      expect(decrypted.cardNumber, '6222 0000 1234 5678');
      expect(decrypted.cvv, '123');
    });
  });
}
