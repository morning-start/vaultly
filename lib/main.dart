import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'core/routes/app_router.dart';
import 'features/auth/presentation/auto_lock_providers.dart';
import 'features/autofill/presentation/ios_autofill_providers.dart';
import 'features/settings/settings_providers.dart';
import 'features/vault/presentation/vault_providers.dart';
import 'ui/theme/app_theme.dart';

/// 应用入口。
///
/// 负责完成 Flutter 框架初始化，并将路由、主题、本地化与
/// 自动锁定监听统一挂载到 `ProviderScope` 下。
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: VaultlyApp()));
}

/// Vaultly 根组件。
///
/// [AutoLockActivityListener] 包裹整个应用，监听全局用户活动与
/// 生命周期事件，驱动闲置自动锁定。
/// 主题模式由设置中心（[settingsProvider]）驱动并持久化。
class VaultlyApp extends ConsumerStatefulWidget {
  const VaultlyApp({super.key});

  @override
  ConsumerState<VaultlyApp> createState() => _VaultlyAppState();
}

class _VaultlyAppState extends ConsumerState<VaultlyApp>
    with WidgetsBindingObserver {
  static bool get _isIOS =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isIOS || state != AppLifecycleState.resumed) return;
    final settings = ref.read(settingsProvider);
    if (!settings.isLoaded) return;
    final vault = ref.read(vaultNotifierProvider);
    unawaited(
      ref
          .read(iosAutofillSyncProvider)
          .requestSync(
            enabled: settings.iosAutofillEnabled,
            vaultUnlocked: vault.isLoaded && vault.error == null,
            entries: vault.entries,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isIOS) {
      // 保持 iOS 自动填充同步器常驻，监听设置与保险库状态
      ref.watch(iosAutofillSyncProvider);
    }
    final router = ref.watch(appRouterProvider);
    final themeMode = ref.watch(settingsProvider.select((s) => s.themeMode));

    return AutoLockActivityListener(
      child: MaterialApp.router(
        title: 'Vaultly',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: themeMode,
        routerConfig: router,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      ),
    );
  }
}
