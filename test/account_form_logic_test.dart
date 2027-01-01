import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/vault/presentation/widgets/entry_forms/credential_draft.dart';
import 'package:vaultly/features/vault/presentation/widgets/entry_forms/entry_form_controllers.dart';
import 'package:vaultly_core/vaultly_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime(2026, 1, 1, 12);

  AccountCredential cred(
    String id,
    CredentialKind kind, {
    String label = '',
    String secret = '',
    bool isPrimary = false,
    DateTime? archivedAt,
    List<String> usedRecoveryCodes = const [],
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: label,
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    usedRecoveryCodes: usedRecoveryCodes,
    createdAt: t0,
    updatedAt: t0,
  );

  test('loadFrom 把主密码放进 password 控制器，其余附庸进 drafts', () {
    final c = EntryFormControllers();
    addTearDown(c.dispose);
    final entry = LoginEntry(
      id: 'a',
      title: 'Demo',
      createdAt: t0,
      updatedAt: t0,
      username: 'alice',
      credentials: [
        cred(
          'p1',
          CredentialKind.password,
          label: '当前密码',
          secret: 'pw',
          isPrimary: true,
        ),
        cred(
          'h1',
          CredentialKind.password,
          label: '旧密码',
          secret: 'old',
          archivedAt: t0,
        ),
        cred(
          't1',
          CredentialKind.totp,
          label: '主验证器',
          secret: 'JBSW',
          isPrimary: true,
        ),
      ],
    );

    c.loadFrom(entry);

    expect(c.username.text, 'alice');
    expect(c.password.text, 'pw');
    expect(c.credentials.map((d) => d.id), ['h1', 't1']);
  });

  test('mergeLoginCredentials 修改主密码时归档旧密码并保留 TOTP', () {
    final original = LoginEntry(
      id: 'a',
      title: 'Demo',
      createdAt: t0,
      updatedAt: t0,
      credentials: [
        cred(
          'p1',
          CredentialKind.password,
          label: '当前密码',
          secret: 'old',
          isPrimary: true,
        ),
        cred(
          't1',
          CredentialKind.totp,
          label: '主验证器',
          secret: 'JBSW',
          isPrimary: true,
        ),
      ],
    );
    final totp = CredentialDraft.fromCredential(original.credentials[1]);

    final merged = mergeLoginCredentials(
      original: original,
      currentPassword: 'new',
      drafts: [totp],
      now: t0.add(const Duration(days: 1)),
      idGenerator: () => 'p2',
    );

    final old = merged.firstWhere((c) => c.id == 'p1');
    final fresh = merged.firstWhere((c) => c.id == 'p2');
    expect(old.archivedAt, isNotNull);
    expect(old.isPrimary, isFalse);
    expect(fresh.secret, 'new');
    expect(fresh.isPrimary, isTrue);
    expect(
      merged.any((c) => c.kind == CredentialKind.totp && c.isPrimary),
      isTrue,
    );
    totp.dispose();
  });

  test('mergeLoginCredentials 密码未变时复用原附庸 id', () {
    final original = LoginEntry(
      id: 'a',
      title: 'Demo',
      createdAt: t0,
      updatedAt: t0,
      credentials: [
        cred(
          'p1',
          CredentialKind.password,
          label: '当前密码',
          secret: 'same',
          isPrimary: true,
        ),
      ],
    );

    final merged = mergeLoginCredentials(
      original: original,
      currentPassword: 'same',
      drafts: const [],
      now: t0.add(const Duration(hours: 1)),
      idGenerator: () => 'should-not-be-used',
    );

    expect(merged.single.id, 'p1');
    expect(merged.single.secret, 'same');
  });

  test('保存时保留仍存在的恢复码已使用标记', () {
    final original = LoginEntry(
      id: 'a',
      title: 'Demo',
      createdAt: t0,
      updatedAt: t0,
      credentials: [
        cred(
          'r1',
          CredentialKind.recoveryCodes,
          label: '恢复码',
          secret: 'AAAA-BBBB\nCCCC-DDDD',
          usedRecoveryCodes: ['AAAA-BBBB', 'GONE-CODE'],
        ),
      ],
    );
    final draft = CredentialDraft.fromCredential(original.credentials.single);
    addTearDown(draft.dispose);

    final merged = mergeLoginCredentials(
      original: original,
      currentPassword: '',
      drafts: [draft],
      now: t0.add(const Duration(hours: 1)),
      idGenerator: () => 'unused',
    );

    expect(merged.single.usedRecoveryCodes, ['AAAA-BBBB']);
  });

  test('多 TOTP 草稿保存后只有第一条是主验证器', () {
    final t1 = CredentialDraft(
      kind: CredentialKind.totp,
      label: 'A',
      secret: 'S1',
      isPrimary: true,
    );
    final t2 = CredentialDraft(
      kind: CredentialKind.totp,
      label: 'B',
      secret: 'S2',
      isPrimary: true,
    );
    addTearDown(() {
      t1.dispose();
      t2.dispose();
    });

    final merged = mergeLoginCredentials(
      original: null,
      currentPassword: '',
      drafts: [t1, t2],
      now: t0,
      idGenerator: () => 'unused',
    );

    expect(
      merged.where((c) => c.kind == CredentialKind.totp && c.isPrimary).length,
      1,
    );
    expect(
      merged
          .firstWhere((c) => c.kind == CredentialKind.totp && c.isPrimary)
          .label,
      'A',
    );
  });
}
