import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/vault/data/vault_service.dart';
import 'package:vaultly/features/vault/presentation/entry_detail_page.dart';
import 'package:vaultly/features/vault/presentation/vault_providers.dart';
import 'package:vaultly/ui/theme/app_theme.dart';
import 'package:vaultly/ui/theme/vaultly_colors.dart';
import 'package:vaultly_core/vaultly_core.dart';

import 'helpers/mock_secure_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MockSecureStorage storage;
  final t0 = DateTime(2026, 1, 1, 12);

  setUp(() {
    storage = MockSecureStorage();
    FlutterSecureStoragePlatform.instance = storage;
    VaultService.reset();
  });

  tearDown(VaultService.reset);

  AccountCredential cred(
    String id,
    CredentialKind kind, {
    required String label,
    required String secret,
    bool isPrimary = false,
    DateTime? archivedAt,
    int? digits,
    int? period,
    String? algorithm,
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: label,
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    totpDigits: digits,
    totpPeriod: period,
    totpAlgorithm: algorithm,
    createdAt: t0,
    updatedAt: t0,
  );

  LoginEntry account() => LoginEntry(
    id: 'acc-1',
    title: 'GitHub',
    createdAt: t0,
    updatedAt: t0,
    username: 'alice',
    credentials: [
      cred(
        'p1',
        CredentialKind.password,
        label: '当前密码',
        secret: 'P@ss!',
        isPrimary: true,
      ),
      cred(
        't1',
        CredentialKind.totp,
        label: '主验证器',
        secret: 'JBSWY3DPEHPK3PXP',
        isPrimary: true,
        digits: 6,
        period: 30,
        algorithm: 'sha1',
      ),
      cred(
        't2',
        CredentialKind.totp,
        label: '备用验证器',
        secret: 'JBSWY3DPEHPK3PXP',
        isPrimary: false,
        digits: 8,
        period: 60,
        algorithm: 'sha1',
      ),
      cred(
        'r1',
        CredentialKind.recoveryCodes,
        label: 'GitHub 恢复码',
        secret: 'AAAA-BBBB\nCCCC-DDDD',
      ),
      cred(
        'h1',
        CredentialKind.password,
        label: '旧密码',
        secret: 'OldP@ss!',
        archivedAt: t0,
      ),
    ],
  );

  testWidgets('详情页展示多张 TOTP 卡片，恢复码默认折叠，显示历史密码入口', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(vaultNotifierProvider.notifier);
    await notifier.unlock(testKey());
    await notifier.addEntry(account());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const EntryDetailPage(entryId: 'acc-1'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('主验证器 · 每 30 秒刷新'), findsOneWidget);
    expect(find.text('备用验证器 · 每 60 秒刷新'), findsOneWidget);
    expect(find.textContaining('AAAA-BBBB'), findsNothing);
    expect(find.text('历史密码（1）'), findsOneWidget);

    await tester.tap(find.text('GitHub 恢复码'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('AAAA-BBBB'), findsOneWidget);

    final checkbox = find.byKey(
      const ValueKey('recovery-checkbox-r1-AAAA-BBBB'),
    );
    await tester.ensureVisible(checkbox);
    await tester.pump();
    await tester.tap(checkbox);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    final updated =
        container.read(vaultEntryByIdProvider('acc-1')) as LoginEntry;
    final group = updated.credentials.firstWhere((c) => c.id == 'r1');
    expect(group.usedRecoveryCodes, ['AAAA-BBBB']);

    final codeText = tester.widget<SelectableText>(
      find.byKey(const ValueKey('recovery-code-r1-AAAA-BBBB')),
    );
    final colorScheme = Theme.of(
      tester.element(find.byType(EntryDetailPage)),
    ).colorScheme;
    expect(codeText.style?.decoration, TextDecoration.lineThrough);
    expect(codeText.style?.color, colorScheme.textMuted);

    await tester.tap(checkbox);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final unchecked =
        container.read(vaultEntryByIdProvider('acc-1')) as LoginEntry;
    expect(
      unchecked.credentials.firstWhere((c) => c.id == 'r1').usedRecoveryCodes,
      isEmpty,
    );
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);

    await tester.pumpWidget(const SizedBox());
  });
}
