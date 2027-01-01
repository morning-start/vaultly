import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/vault/data/vault_service.dart';
import 'package:vaultly/features/vault/presentation/add_entry_page.dart';
import 'package:vaultly/features/vault/presentation/vault_providers.dart';
import 'package:vaultly/ui/theme/app_theme.dart';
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

  Future<void> pumpAddEntryPage(
    WidgetTester tester, {
    required ProviderContainer container,
    String? entryId,
  }) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: AddEntryPage(entryId: entryId),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }

  void expectNavTextsNotOverlapping(WidgetTester tester, String title) {
    final cancel = tester.getRect(find.text('取消'));
    final heading = tester.getRect(find.text(title));
    final save = tester.getRect(find.text('保存'));

    expect(
      cancel.right,
      lessThanOrEqualTo(heading.left),
      reason: '「取消」不应与标题「$title」重叠',
    );
    expect(
      heading.right,
      lessThanOrEqualTo(save.left),
      reason: '标题「$title」不应与「保存」重叠',
    );
  }

  testWidgets('新建条目顶栏：取消 / 添加条目 / 保存互不重叠', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await pumpAddEntryPage(tester, container: container);

    expect(find.text('添加条目'), findsOneWidget);
    expectNavTextsNotOverlapping(tester, '添加条目');
  });

  testWidgets('编辑条目顶栏：取消 / 编辑条目 / 保存互不重叠', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(vaultNotifierProvider.notifier);
    await notifier.unlock(testKey());
    await notifier.addEntry(
      LoginEntry(
        id: 'acc-1',
        title: 'GitHub',
        createdAt: t0,
        updatedAt: t0,
        credentials: [
          AccountCredential(
            id: 'p1',
            kind: CredentialKind.password,
            label: '当前密码',
            secret: 'P@ss!',
            isPrimary: true,
            createdAt: t0,
            updatedAt: t0,
          ),
        ],
      ),
    );

    await pumpAddEntryPage(tester, container: container, entryId: 'acc-1');

    expect(find.text('编辑条目'), findsOneWidget);
    expectNavTextsNotOverlapping(tester, '编辑条目');
  });
}
