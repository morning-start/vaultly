import 'package:test/test.dart';
import 'package:vaultly_core/vaultly_core.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);

  AccountCredential cred(
    String id,
    CredentialKind kind, {
    String label = 'l',
    String secret = 's',
    bool isPrimary = false,
    DateTime? archivedAt,
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: label,
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    createdAt: t0,
    updatedAt: t0,
  );

  LoginEntry login(List<AccountCredential> credentials) => LoginEntry(
    id: 'acc',
    title: 'Demo',
    createdAt: t0,
    updatedAt: t0,
    credentials: credentials,
  );

  test('primaryPassword / activePasswords / archivedPasswords 正确分类', () {
    final entry = login([
      cred('p-old', CredentialKind.password, isPrimary: false, archivedAt: t0),
      cred('p1', CredentialKind.password, label: '当前密码', isPrimary: true),
      cred('p2', CredentialKind.password, label: '备用密码'),
    ]);

    expect(entry.primaryPassword?.id, 'p1');
    expect(entry.activePasswords.map((c) => c.id), ['p1', 'p2']);
    expect(entry.archivedPasswords.map((c) => c.id), ['p-old']);
  });

  test('primaryTotp 无主时回退第一条 TOTP', () {
    final entry = login([
      cred('t1', CredentialKind.totp, label: '主验证器'),
      cred('t2', CredentialKind.totp, label: '备用验证器'),
    ]);
    expect(entry.primaryTotp?.id, 't1');
  });

  test('rotatePrimaryPassword 归档旧主密码并设置新主密码', () {
    final entry = login([
      cred('p1', CredentialKind.password, secret: 'old', isPrimary: true),
      cred('t1', CredentialKind.totp, isPrimary: true),
    ]);

    final rotated = entry.rotatePrimaryPassword(
      cred('p2', CredentialKind.password, secret: 'new', isPrimary: true),
      at: t0.add(const Duration(days: 1)),
    );

    final oldPw = rotated.credentials.firstWhere((c) => c.id == 'p1');
    final newPw = rotated.credentials.firstWhere((c) => c.id == 'p2');
    expect(oldPw.isPrimary, isFalse);
    expect(oldPw.archivedAt, isNotNull);
    expect(newPw.isPrimary, isTrue);
    expect(rotated.primaryPassword?.secret, 'new');
  });

  test('normalizeCredentialPrimaries 保证同 kind 仅一个主附庸', () {
    final credentials = [
      cred('p1', CredentialKind.password, isPrimary: true),
      cred('p2', CredentialKind.password, isPrimary: true),
      cred('t1', CredentialKind.totp, isPrimary: true),
      cred('t2', CredentialKind.totp, isPrimary: true),
      cred('r1', CredentialKind.recoveryCodes, isPrimary: true),
    ];

    normalizeCredentialPrimaries(credentials);

    expect(
      credentials.where((c) => c.kind == CredentialKind.password && c.isPrimary).map((c) => c.id),
      ['p1'],
    );
    expect(
      credentials.where((c) => c.kind == CredentialKind.totp && c.isPrimary).map((c) => c.id),
      ['t1'],
    );
    expect(
      credentials.where((c) => c.kind == CredentialKind.recoveryCodes && c.isPrimary),
      isEmpty,
    );
  });

  test('搜索匹配附庸 label，不匹配 secret', () {
    final entry = login([
      cred(
        't1',
        CredentialKind.totp,
        label: '备用验证器',
        secret: 'JBSWY3DPEHPK3PXP',
        isPrimary: true,
      ),
    ]);
    final strategy = const LoginEntrySearchStrategy();

    expect(strategy.matches(entry, '备用'), isTrue);
    expect(strategy.matches(entry, 'jbsWY3'.toLowerCase()), isFalse);
  });
}
