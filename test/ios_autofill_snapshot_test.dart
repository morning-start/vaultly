import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/autofill/domain/autofill_snapshot.dart';
import 'package:vaultly_core/vaultly_core.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);

  AccountCredential credential({
    required String id,
    required String secret,
    bool isPrimary = true,
    DateTime? archivedAt,
    CredentialKind kind = CredentialKind.password,
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: '当前密码',
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    createdAt: t0,
    updatedAt: t0,
  );

  LoginEntry login({
    String id = 'acc-1',
    String title = 'GitHub',
    String? username = 'alice',
    String? email,
    String? url = 'https://github.com/login',
    List<AccountCredential>? credentials,
  }) => LoginEntry(
    id: id,
    title: title,
    createdAt: t0,
    updatedAt: t0,
    username: username,
    email: email,
    url: url,
    credentials:
        credentials ??
        [credential(id: '$id-p1', secret: 'P@ss!', isPrimary: true)],
  );

  group('normalizeAutofillDomain', () {
    test('提取并规范化域名', () {
      expect(normalizeAutofillDomain('https://github.com/login'), 'github.com');
      expect(normalizeAutofillDomain('github.com/login'), 'github.com');
      expect(
        normalizeAutofillDomain('  HTTP://WWW.Example.COM:8080/a  '),
        'example.com',
      );
      expect(normalizeAutofillDomain('https://www.github.com.'), 'github.com');
      expect(
        normalizeAutofillDomain('https://sub.example.com/path?q=1'),
        'sub.example.com',
      );
    });

    test('无效或空 URL 返回 null', () {
      expect(normalizeAutofillDomain(null), isNull);
      expect(normalizeAutofillDomain(''), isNull);
      expect(normalizeAutofillDomain('   '), isNull);
      expect(normalizeAutofillDomain('localhost'), isNull);
      expect(normalizeAutofillDomain('https://intranet'), isNull);
    });
  });

  group('buildAutofillEntries', () {
    test('只保留有域名和当前密码的登录条目', () {
      final entries = <VaultEntry>[
        login(id: 'github'),
        login(id: 'no-url', url: null),
        login(id: 'no-password', credentials: const []),
        login(
          id: 'archived-only',
          credentials: [
            credential(
              id: 'old',
              secret: 'old',
              archivedAt: t0,
              isPrimary: false,
            ),
          ],
        ),
        SecureNoteEntry(id: 'note', title: '笔记', createdAt: t0, updatedAt: t0),
        BankCardEntry(id: 'card', title: '银行卡', createdAt: t0, updatedAt: t0),
      ];

      final result = buildAutofillEntries(entries);

      expect(result.map((e) => e.id), ['github']);
      expect(result.single.domain, 'github.com');
      expect(result.single.username, 'alice');
      expect(result.single.password, 'P@ss!');
    });

    test('优先使用主密码，用户名缺失时回退邮箱', () {
      final entry = login(
        id: 'mail',
        username: null,
        email: 'bob@example.com',
        url: 'https://mail.example.com',
        credentials: [
          credential(id: 'secondary', secret: 'second', isPrimary: false),
          credential(id: 'primary', secret: 'primary', isPrimary: true),
        ],
      );

      final result = buildAutofillEntries([entry]);

      expect(result.single.username, 'bob@example.com');
      expect(result.single.password, 'primary');
      expect(result.single.title, 'GitHub');
    });

    test('空标题回退域名并按标题排序', () {
      final result = buildAutofillEntries([
        login(id: 'b', title: 'Beta', url: 'https://beta.example.com'),
        login(id: 'a', title: '  ', url: 'https://alpha.example.com'),
      ]);

      expect(result.map((e) => e.id), ['a', 'b']);
      expect(result.first.title, 'alpha.example.com');
    });
  });

  group('buildAutofillSnapshot', () {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    final nonce = Uint8List.fromList(List<int>.generate(12, (i) => i + 10));

    test('索引只含非敏感元数据，负载可解密且不含明文密码', () {
      final entries = [
        const AutofillEntry(
          id: 'acc-1',
          title: 'GitHub',
          username: 'alice',
          domain: 'github.com',
          password: 'S3cret-P@ss',
        ),
        const AutofillEntry(
          id: 'acc-2',
          title: 'GitLab',
          username: 'bob',
          domain: 'gitlab.com',
          password: 'Another-Secret',
        ),
      ];

      final snapshot = buildAutofillSnapshot(
        entries: entries,
        keyBytes: key,
        nonce: nonce,
      );

      final index = jsonDecode(snapshot.indexJson) as Map<String, dynamic>;
      expect(index['version'], 1);
      final indexEntries = index['entries'] as List<dynamic>;
      expect(indexEntries, hasLength(2));
      expect(
        (indexEntries.first as Map<String, dynamic>)['domain'],
        'github.com',
      );
      expect(snapshot.indexJson.contains('S3cret-P@ss'), isFalse);
      expect(snapshot.indexJson.contains('Another-Secret'), isFalse);

      expect(snapshot.payloadJson.contains('S3cret-P@ss'), isFalse);
      final envelope = jsonDecode(snapshot.payloadJson) as Map<String, dynamic>;
      expect(envelope['version'], 1);
      expect(base64Decode(envelope['nonce'] as String), hasLength(12));
      expect(base64Decode(envelope['tag'] as String), hasLength(16));

      final combined = Uint8List.fromList([
        ...base64Decode(envelope['ciphertext'] as String),
        ...base64Decode(envelope['tag'] as String),
      ]);
      final encrypter = Encrypter(AES(Key(key), mode: AESMode.gcm));
      final plain = encrypter.decrypt(
        Encrypted(combined),
        iv: IV(base64Decode(envelope['nonce'] as String)),
      );
      final payload = jsonDecode(plain) as Map<String, dynamic>;
      expect(payload['version'], 1);
      expect(payload['passwords'], {
        'acc-1': 'S3cret-P@ss',
        'acc-2': 'Another-Secret',
      });
    });

    test('密钥与 nonce 长度非法时拒绝构建', () {
      expect(
        () => buildAutofillSnapshot(entries: const [], keyBytes: Uint8List(16)),
        throwsArgumentError,
      );
      expect(
        () => buildAutofillSnapshot(
          entries: const [],
          keyBytes: key,
          nonce: Uint8List(8),
        ),
        throwsArgumentError,
      );
    });
  });
}
