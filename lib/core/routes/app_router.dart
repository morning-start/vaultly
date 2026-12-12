import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/theme/vaultly_colors.dart';
import '../../features/auth/presentation/splash_page.dart';
import '../../features/auth/presentation/setup_password_page.dart';
import '../../features/auth/presentation/unlock_page.dart';
import '../../features/auth/presentation/biometric_settings_page.dart';
import '../../features/auth/presentation/auth_providers.dart';
import '../../features/auth/domain/auth_state.dart';
import '../../features/vault/presentation/vault_page.dart';
import '../../features/vault/presentation/favorites_page.dart';
import '../../features/vault/presentation/add_entry_page.dart';
import '../../features/vault/presentation/entry_detail_page.dart';
import '../../features/vault/presentation/trash_page.dart';
import 'package:vaultly_core/vaultly_core.dart';
import '../../features/tools/presentation/tools_page.dart';
import '../../features/settings/presentation/settings_page.dart';
import '../../features/settings/presentation/auth_lock_bridge.dart';
import '../../features/sync/presentation/webdav_config_page.dart';
import '../../features/sync/presentation/webdav_sync_page.dart';
import '../../features/tools/presentation/totp_qr_scanner_page.dart';
import '../../features/tools/totp_service.dart';

/// 应用路由配置
///
/// 使用 GoRouter 进行路由管理，并通过 AuthStatus 状态机实现显式路由守卫。
/// 解锁后的主界面采用 StatefulShellRoute 底部四 Tab 结构
/// （保险库 / 收藏 / 工具 / 设置），各 Tab 状态独立保持。
final appRouterProvider = Provider<GoRouter>((ref) {
  final authState = ref.watch(authNotifierProvider);
  final authStatus = AuthStatus.from(authState);

  // 将真实锁定动作注入设置页的锁定桥（settings 不反向依赖 auth）。
  // 延迟到微任务执行：Provider 初始化期间不允许修改其他 Provider。
  Future.microtask(() {
    ref.read(authLockBridgeProvider.notifier).state = () {
      ref.read(authNotifierProvider.notifier).lock();
    };
  });

  return GoRouter(
    initialLocation: '/',
    debugLogDiagnostics: false,
    redirect: (context, state) {
      final location = state.uri.path;

      switch (authStatus) {
        case AuthStatusLoading():
          // 启动阶段仅允许停留在启动页
          return location == '/' ? null : '/';

        case AuthStatusUnlocked():
          // 已解锁时，将认证页面重定向到保险库
          if (location == '/' ||
              location == '/setup' ||
              location == '/unlock') {
            return '/vault';
          }
          return null;

        case AuthStatusLocked():
          // 已设置密码但未解锁，只允许进入解锁页
          return location != '/unlock' ? '/unlock' : null;

        case AuthStatusNeedsSetup():
          // 首次使用，仅开放设置页
          return location != '/setup' ? '/setup' : null;
      }
    },
    routes: [
      // 启动页
      GoRoute(path: '/', builder: (context, state) => const SplashPage()),

      // 设置主密码页
      GoRoute(
        path: '/setup',
        pageBuilder: (context, state) => _fadePage(const SetupPasswordPage()),
      ),

      // 解锁页
      GoRoute(
        path: '/unlock',
        pageBuilder: (context, state) => _fadePage(const UnlockPage()),
      ),

      // 主界面：底部四 Tab
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return _HomeShell(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/vault',
                pageBuilder: (context, state) => _fadePage(const VaultPage()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/favorites',
                pageBuilder: (context, state) =>
                    _fadePage(const FavoritesPage()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/tools',
                pageBuilder: (context, state) => _fadePage(const ToolsPage()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                routes: [
                  GoRoute(
                    path: 'biometric',
                    builder: (context, state) => const BiometricSettingsPage(),
                  ),
                ],
                pageBuilder: (context, state) =>
                    _fadePage(const SettingsPage()),
              ),
            ],
          ),
        ],
      ),

      // 添加条目页（全屏推入，不进 shell）
      GoRoute(
        path: '/add',
        pageBuilder: (context, state) {
          final typeStr = state.uri.queryParameters['type'];
          final type = typeStr != null
              ? EntryType.values.firstWhere(
                  (e) => e.name == typeStr,
                  orElse: () => EntryType.login,
                )
              : null;
          // 扫码结果（otpauth）直接带进表单，免去手抄密钥
          final scanned = state.extra is TOTPConfig
              ? state.extra as TOTPConfig
              : null;
          return _slideUpPage(
            AddEntryPage(initialEntryType: type, scannedTotp: scanned),
          );
        },
      ),

      // TOTP 二维码扫描页（全屏推入，扫码结果通过 pop 值回传）
      GoRoute(
        path: '/scan-totp',
        pageBuilder: (context, state) =>
            _slideUpPage(const TotpQrScannerPage()),
      ),

      // 条目详情页
      GoRoute(
        path: '/entry/:id',
        pageBuilder: (context, state) {
          final id = state.pathParameters['id']!;
          return _fadePage(EntryDetailPage(entryId: id));
        },
      ),

      // 编辑条目页
      GoRoute(
        path: '/entry/:id/edit',
        pageBuilder: (context, state) {
          final id = state.pathParameters['id']!;
          return _slideUpPage(AddEntryPage(entryId: id));
        },
      ),

      // 回收站（全屏推入，不进 shell）
      GoRoute(
        path: '/trash',
        pageBuilder: (context, state) => _fadePage(const TrashPage()),
      ),

      // WebDAV 同步页（保留旧路径，设置中心跳转）
      GoRoute(
        path: '/webdav',
        pageBuilder: (context, state) => _fadePage(const WebDAVSyncPage()),
      ),

      // WebDAV 配置页
      GoRoute(
        path: '/webdav/config',
        pageBuilder: (context, state) => _fadePage(const WebDAVConfigPage()),
      ),
    ],

    // 错误页面
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 64, color: Colors.red),
            const SizedBox(height: 16),
            Text('页面未找到', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text(state.error?.toString() ?? '未知错误'),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => context.go('/'),
              child: const Text('返回首页'),
            ),
          ],
        ),
      ),
    ),
  );
});

/// 主界面外壳：毛玻璃底部标签栏 + 各 Tab 内容
class _HomeShell extends StatelessWidget {
  final StatefulNavigationShell navigationShell;

  const _HomeShell({required this.navigationShell});

  @override
  Widget build(BuildContext context) {
    // FAB 必须放在这一层 Scaffold：它带 bottomNavigationBar，
    // Flutter 会自动把 FAB 抬到底部标签栏之上；
    // 放在各分支页面里会被 extendBody 的毛玻璃标签栏盖住（曾因此「消失」）。
    final showAddButton = navigationShell.currentIndex == 0;

    return Scaffold(
      extendBody: true,
      body: navigationShell,
      bottomNavigationBar: _GlassTabBar(
        currentIndex: navigationShell.currentIndex,
        onSelected: (index) => navigationShell.goBranch(
          index,
          initialLocation: index == navigationShell.currentIndex,
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      floatingActionButton: showAddButton
          ? _AddEntryFab(onTap: () => context.push('/add'))
          : null,
    );
  }
}

/// 底部标签定义（图标沿用 Material 线性 / 面性双档）
class _TabSpec {
  const _TabSpec({
    required this.label,
    required this.icon,
    required this.activeIcon,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// 毛玻璃底部标签栏
///
/// 对齐原型 tabbar：总高 83（含 home indicator 安全区）、blur 24 背景、
/// 顶部 1px 描边、图标 24 + 文字 12，选中主色加粗。
class _GlassTabBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onSelected;

  const _GlassTabBar({required this.currentIndex, required this.onSelected});

  static const List<_TabSpec> _tabs = [
    _TabSpec(
      label: '保险库',
      icon: Icons.shield_outlined,
      activeIcon: Icons.shield_rounded,
    ),
    _TabSpec(
      label: '收藏',
      icon: Icons.star_border_rounded,
      activeIcon: Icons.star_rounded,
    ),
    _TabSpec(
      label: '工具',
      icon: Icons.tune_rounded,
      activeIcon: Icons.tune_rounded,
    ),
    _TabSpec(
      label: '设置',
      icon: Icons.settings_outlined,
      activeIcon: Icons.settings_rounded,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final safeBottom = MediaQuery.viewPaddingOf(context).bottom;

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          height: 74 + safeBottom,
          padding: EdgeInsets.only(top: 9, bottom: safeBottom),
          decoration: BoxDecoration(
            color: colorScheme.tabBar.withAlpha(224),
            border: Border(top: BorderSide(color: colorScheme.hairline)),
          ),
          child: Row(
            children: [
              for (var i = 0; i < _tabs.length; i++)
                Expanded(
                  child: _TabButton(
                    spec: _tabs[i],
                    selected: i == currentIndex,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onSelected(i);
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单个标签：图标 + 文字，选中态主色加粗
class _TabButton extends StatelessWidget {
  final _TabSpec spec;
  final bool selected;
  final VoidCallback onTap;

  const _TabButton({
    required this.spec,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = selected ? colorScheme.primary : colorScheme.textMuted;

    return Semantics(
      button: true,
      selected: selected,
      label: spec.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? spec.activeIcon : spec.icon,
              size: 24,
              color: color,
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: AppTokens.animFast,
              style: Theme.of(context).textTheme.labelMedium!.copyWith(
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
              child: Text(spec.label),
            ),
          ],
        ),
      ),
    );
  }
}

/// 新建条目 FAB（图标 + 「新建」文案）
///
/// 只用图标时用户找不到入口，所以保留文字标签；
/// 位置由外层 Scaffold 负责（自动浮在毛玻璃标签栏之上）。
class _AddEntryFab extends StatelessWidget {
  const _AddEntryFab({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(AppTokens.radiusL);

    return Semantics(
      button: true,
      label: '新建条目',
      child: Container(
        height: AppTokens.fabSize,
        decoration: BoxDecoration(
          color: colorScheme.primary,
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: colorScheme.primary.withAlpha(90),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTokens.spaceL + 2,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.add_rounded,
                    size: 22,
                    color: colorScheme.onPrimary,
                  ),
                  const SizedBox(width: AppTokens.spaceXS + 2),
                  Text(
                    '新建',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onPrimary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 页面淡入过渡
Page<void> _fadePage(Widget child) => CustomTransitionPage<void>(
  child: child,
  transitionDuration: const Duration(milliseconds: 240),
  transitionsBuilder: (context, animation, secondaryAnimation, child) =>
      FadeTransition(opacity: animation, child: child),
);

/// 底部上滑过渡（创建流页面）
Page<void> _slideUpPage(Widget child) => CustomTransitionPage<void>(
  child: child,
  transitionDuration: const Duration(milliseconds: 280),
  transitionsBuilder: (context, animation, secondaryAnimation, child) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
    );
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 0.08),
        end: Offset.zero,
      ).animate(curved),
      child: FadeTransition(opacity: curved, child: child),
    );
  },
);

/// 路由扩展方法
extension GoRouterExtension on BuildContext {
  /// 跳转到保险库主页
  void goToVault() => go('/vault');

  /// 跳转到解锁页
  void goToUnlock() => go('/unlock');

  /// 跳转到设置页
  void goToSetup() => go('/setup');

  /// 跳转到添加条目页
  void goToAddEntry({String? type}) {
    if (type != null) {
      go('/add?type=$type');
    } else {
      go('/add');
    }
  }

  /// 跳转到条目详情页
  void goToEntryDetail(String id) => go('/entry/$id');

  /// 跳转到编辑条目页
  void goToEditEntry(String id) => go('/entry/$id/edit');
}
