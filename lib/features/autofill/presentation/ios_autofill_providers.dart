import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/settings_providers.dart';
import '../../vault/domain/vault_notifier.dart';
import '../../vault/presentation/vault_providers.dart';
import '../data/ios_autofill_platform.dart';
import '../domain/ios_autofill_sync.dart';

/// iOS 自动填充原生端口提供者（测试可 override）。
final iosAutofillPlatformProvider = Provider<IosAutofillPlatform>((ref) {
  return const MethodChannelIosAutofillPlatform();
});

/// iOS 自动填充同步器。
///
/// 由 App 根部在 iOS 平台保持监听：设置加载/开关变化、保险库解锁/条目变化、
/// 锁定时自动重建或清除快照。未开启自动填充时保持清空系统索引。
final iosAutofillSyncProvider = Provider<IosAutofillSync>((ref) {
  final sync = IosAutofillSync(ref.watch(iosAutofillPlatformProvider));

  void scheduleSync() {
    final settings = ref.read(settingsProvider);
    if (!settings.isLoaded) return;
    final vault = ref.read(vaultNotifierProvider);
    final vaultUnlocked = vault.isLoaded && vault.error == null;
    unawaited(
      sync.requestSync(
        enabled: settings.iosAutofillEnabled,
        vaultUnlocked: vaultUnlocked,
        entries: vault.entries,
      ),
    );
  }

  ref.listen<SettingsState>(settingsProvider, (_, _) => scheduleSync());
  ref.listen<VaultState>(vaultNotifierProvider, (_, _) => scheduleSync());
  return sync;
});
