import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/auth/data/auth_service.dart';
import 'package:vaultly/features/auth/data/biometric_service.dart';
import 'package:vaultly/features/auth/domain/auth_notifier.dart';
import 'package:vaultly/features/vault/data/vault_service.dart';
import 'package:vaultly/features/vault/domain/vault_notifier.dart';
import 'package:vaultly_core/vaultly_core.dart';

import 'helpers/mock_secure_storage.dart';

class _FakeBiometricService extends BiometricService {
  @override
  Future<bool> authenticate({String? reason}) async => true;
  @override
  Future<bool> isBiometricEnrolled() async => true;
  @override
  Future<String> getBiometricTypeName() async => '指纹';
  @override
  Future<bool> isDeviceSupported() async => true;
  @override
  Future<bool> isBiometricAvailable() async => true;
}

/// 回归：DEK 已写入、但本地数据仍是 masterSecret 加密（迁移中途被杀）
///
/// 修复前：verifyMasterPassword 认为迁移已完成，会话密钥给 DEK → 两个存储区都解不开
/// → 永久「保险库解密失败」（用户反馈的现象）。
/// 修复后：解锁仍会拿到 DEK，但加载失败时回退到 masterSecret 把数据读回，
/// 并丢弃那个没派上用场的 DEK，下次解锁重走迁移。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MockSecureStorage storage;
  late AuthService auth;
  const master = 'pw-test';

  setUp(() {
    storage = MockSecureStorage();
    FlutterSecureStoragePlatform.instance = storage;
    VaultService.reset();
    auth = AuthService(
      secureStorage: const FlutterSecureStorage(),
      biometricService: _FakeBiometricService(),
    );
  });

  tearDown(VaultService.reset);

  VaultEntry login(String id) => LoginEntry(
    id: id,
    title: '条目 $id',
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
    username: 'u-$id',
    password: 'p-$id',
  );

  /// 造一个「旧安装 + 迁移被打断」的存储区
  Future<Uint8List> seedHalfMigrated() async {
    final km = CryptoService.generateKeyMaterial(master);
    storage.store['master_salt'] = base64Encode(km.salt);
    storage.store['master_kdf_params'] = jsonEncode(
      CryptoService.defaultKdfParams(km.salt).toJson(),
    );
    storage.store['master_password_hash'] =
        CryptoService.deriveVerificationHash(master, km.salt);

    final legacy = VaultService(secureStorage: const FlutterSecureStorage());
    legacy.setEncryptionKey(km.key);
    await legacy.addEntry(login('a1'));
    await legacy.addEntry(login('a2'));

    final orphanDek = CryptoService.generateDek();
    storage.store['vault_dek_wrapped'] = jsonEncode(
      CryptoService.wrapKey(
        orphanDek,
        CryptoService.deriveWrapKey(km.key),
      ).toJson(),
    );
    return orphanDek;
  }

  test('半迁移状态：解锁后应回退到旧密钥读回数据，并丢弃未使用的 DEK', () async {
    final orphanDek = await seedHalfMigrated();

    final result = await auth.verifyMasterPassword(master);
    expect(result, isNotNull);
    expect(result!.sessionKey, equals(orphanDek),
        reason: '解锁阶段仍会先用 DEK，这是正常路径');

    var cleaned = false;
    final notifier = VaultNotifier(
      VaultService(secureStorage: const FlutterSecureStorage()),
      fallbackKeyProvider: () => result.masterSecret,
      onFallbackSucceeded: () async {
        cleaned = true;
      },
    );

    await notifier.unlock(result.sessionKey);

    expect(notifier.state.error, isNull, reason: '不应再报保险库解密失败');
    expect(notifier.state.entries.length, 2, reason: '旧数据必须读回来');
    expect(notifier.state.recoveredFromStaleDek, isTrue);
    expect(cleaned, isTrue, reason: '回退成功后要丢弃没派上用场的 DEK');
  });

  test('数据确实由 DEK 加密时不应触发回退（守卫不得误伤）', () async {
    final setup = await auth.setupMasterPassword('new-pw');
    final service = VaultService(secureStorage: const FlutterSecureStorage());
    service.setEncryptionKey(setup.sessionKey);
    await service.addEntry(login('b1'));

    var cleaned = false;
    final notifier = VaultNotifier(
      VaultService(secureStorage: const FlutterSecureStorage()),
      fallbackKeyProvider: () => setup.masterSecret,
      onFallbackSucceeded: () async {
        cleaned = true;
      },
    );

    await notifier.unlock(setup.sessionKey);

    expect(notifier.state.error, isNull);
    expect(notifier.state.entries.length, 1);
    expect(notifier.state.recoveredFromStaleDek, isFalse)
    ;
    expect(cleaned, isFalse, reason: '正常路径不许误删 DEK');
  });

  test('迁移标记：中断状态可见，回退后一并清干净', () async {
    await seedHalfMigrated();
    // 模拟「迁移开过头」：DEK 已写、标记也已立，但 rekey 没做完
    await auth.markDekMigrationPending();
    expect(await auth.hasPendingDekMigration(), isTrue);

    final notifier = AuthNotifier(auth, _FakeBiometricService());
    await notifier.unlock(master);

    // 解锁拿到的是那个 DEK，因此能给出回退密钥；标记仍在，说明状态可见
    expect(notifier.fallbackMasterSecret(), isNotNull);
    expect(await auth.hasPendingDekMigration(), isTrue);

    await notifier.discardStaleDek();
    expect(await auth.hasPendingDekMigration(), isFalse, reason: '回退后标记要清掉');
    expect(await auth.hasWrappedDek(), isFalse, reason: '未完成迁移的 DEK 要删掉');
  });
}
