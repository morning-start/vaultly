---
project: vaultly
version: 4.0.1
type: overview
author: TL
date: 2026-10-31
status: stable
tags: [flutter, password-manager, security, cross-platform]
---

# Vaultly - 项目概览

## 1. 项目简介

**Vaultly** 是一款跨平台密码与敏感信息管理器，基于 Flutter 构建，采用**字段级端到端加密**与**无服务器架构**（同步走用户自备的 WebDAV）。核心领域逻辑抽在纯 Dart 包 `packages/vaultly_core` 中，App / 桌面宿主 / CLI 共用一份实现（ADR-006 R4）。

| 属性 | 值 |
|------|-----|
| 项目名称 | Vaultly |
| 当前版本 | 4.0.1+2 |
| 开发语言 | Dart (SDK ^3.10.8) |
| UI 框架 | Flutter (Material 3) |
| 状态管理 | Riverpod |
| 代码规模 | lib/ 70 个文件 + packages/vaultly_core 领域包，约 1.8 万行 Dart |
| 许可证 | 见 LICENSE |

## 2. 核心功能

### 2.1 安全认证
- **主密码保护**: Argon2id（64MB/3 轮）派生密钥，HKDF 域分离出校验密钥，定长时间比较
- **DEK/KEK 两层密钥**: 随机数据密钥（DEK）加密数据，主密码只负责包装 DEK；改主密码瞬时完成
- **生物识别解锁**: Face ID / 指纹（local_auth）
- **自动锁定**: 全局活动监听，可配置无操作自动锁定
- **防暴力破解**: 5 次失败短锁 5 分钟，10 次失败长锁 30 分钟

### 2.2 保险库管理
- **多类型条目**: 登录凭证 / 银行卡 / 安全笔记 / 身份信息，字段级加密策略逐类型生效
- **回收站与墓碑**: 删除标记化并参与同步，30 天保留期，可恢复/彻底删除
- **收藏 / 文件夹 / 标签**: 快速访问与分类
- **全局搜索**: 当前只匹配标题与标签（`lib/features/vault/presentation/vault_page.dart:44`–`:56`）；按用户名/邮箱/网址/备注/正文的多字段策略已在 `lib/features/vault/presentation/vault_providers.dart:95` 写好但**尚未接线**，输入框提示文案超前于实现（详见 `docs/design/04-能力审计.md` 的 F1）

### 2.3 密码工具
- **密码生成器**: 随机密码 / 密码短语 / PIN，可配置策略
- **密码强度检测**: 实时评估
- **TOTP**: RFC 6238 验证码，支持二维码扫描导入与 OCR 识别（google_mlkit_text_recognition）

### 2.4 同步与备份
- **WebDAV 同步**: 用户自备云存储，端到端加密上传
- **备份信封 v2**: 自描述格式（KDF 参数 + 盐随密文走），任何设备同一主密码均可解开
- **格式版本闸门**: 本地 `schemaVersion: 2`、云端负载 `v2`，高于认知值 fail-closed 拒绝读写
- **合并确定性**: LWW + 墓碑优先 + 内容指纹裁决，多设备不抖动

## 3. 技术栈

```
┌──────────────────────────────────────────────────────────┐
│  表现层   Material 3 │ 4-Tab 导航 │ GoRouter 守卫          │
├──────────────────────────────────────────────────────────┤
│  状态层   Riverpod（Notifier + 派生查询 Provider）          │
├──────────────────────────────────────────────────────────┤
│  领域层   packages/vaultly_core（纯 Dart，零 Flutter 依赖） │
│           crypto / model / 墓碑 / merge / 备份负载 / 异常   │
├──────────────────────────────────────────────────────────┤
│  数据层   VaultService(原子写) │ WebDAV │ SecureStorage    │
└──────────────────────────────────────────────────────────┘
```

### 3.1 核心依赖

| 包名 | 版本 | 用途 |
|------|------|------|
| flutter_riverpod | ^2.6.1 | 响应式状态管理 |
| go_router | ^14.0.0 | 声明式路由 + 状态机守卫 |
| vaultly_core | path | 核心领域层（加密/模型/合并） |
| encrypt + pointycastle | ^5.0.3 / ^3.9.1 | AES-256-GCM 与 Argon2id |
| crypto | ^3.0.6 | 哈希 |
| flutter_secure_storage | ^10.0.0 | 密钥与保险库安全存储 |
| local_auth | ^3.0.1 | 生物识别 |
| otp | ^3.2.0 | TOTP |
| mobile_scanner | ^7.2.0 | QR 扫描 |
| google_mlkit_text_recognition | ^0.13.0 | OCR 识别验证码密钥 |

## 4. 项目结构

```
vaultly/
├── lib/                          # Flutter 应用（feature-first）
│   ├── main.dart                 # 入口（ProviderScope + AutoLock 监听）
│   ├── core/
│   │   ├── app_info.dart         # 版本信息（构建时 --dart-define 注入）
│   │   ├── routes/app_router.dart# 路由 + AuthStatus 状态机守卫
│   │   └── services/auto_lock_service.dart
│   ├── features/
│   │   ├── auth/                 # 认证：DEK/KEK、校验值、生物识别、解锁
│   │   ├── vault/                # 保险库：Service(纯 Repository) + Notifier + 页面
│   │   ├── sync/                 # WebDAV：client / orchestrator / 页面
│   │   ├── tools/                # 生成器 / TOTP / 剪贴板 / OCR
│   │   └── settings/             # 设置中心 + 回收站入口
│   ├── shared/widgets/           # 通用组件（约 12 个，widgets.dart barrel）
│   └── ui/theme/                 # tokens / colors / app_theme（浅色+深色）
├── packages/vaultly_core/        # 纯 Dart 领域包（独立 dart test）
├── test/                         # App 层测试（10 个文件）
├── docs/                         # 项目文档（见 docs/README.md 索引）
├── android/ ios/ windows/ macos/ linux/ web/   # 六平台宿主
└── .github/workflows/            # CI/CD
```

## 5. 页面路由

| 路由 | 页面 | 说明 |
|------|------|------|
| `/` | SplashPage | 启动检测 |
| `/setup` | SetupPasswordPage | 首次设置主密码 |
| `/unlock` | UnlockPage | 解锁（密码/生物识别） |
| `/vault` | VaultPage | 保险库主页（Tab 1） |
| `/favorites` | FavoritesPage | 收藏（Tab 2） |
| `/tools` | ToolsPage | 工具（Tab 3） |
| `/settings` | SettingsPage | 设置中心（Tab 4），子路由 `/biometric` |
| `/add` | AddEntryPage | 添加条目（表单按类型拆分 entry_forms/） |
| `/entry/:id` | EntryDetailPage | 条目详情 |
| `/entry/:id/edit` | AddEntryPage | 编辑条目 |
| `/trash` | TrashPage | 回收站（恢复/彻底删除） |
| `/webdav`、`/webdav/config` | WebDAV 页面 | 同步管理与配置 |

`/vault /favorites /tools /settings` 由 ShellRoute 承载底部 4-Tab 导航；路由守卫基于 AuthStatus 状态机，未解锁访问受限路由自动跳 `/unlock`。

## 6. 质量与测试

| 项 | 现状 |
|----|------|
| App 层测试 | test/ 10 个文件（原子写、DEK 层次、墓碑、认证迁移、同步陈旧提示等） |
| 核心包测试 | packages/vaultly_core/test 8 个文件，`cd packages/vaultly_core && dart test` 独立运行 |
| CI | core 包独立 analyze+test job；App analyze + test（见 CICD.md） |
| 分析 | flutter_lints ^6.0.0 |

## 7. 构建与运行

```bash
flutter pub get                      # 安装依赖（含 vaultly_core path 依赖）
flutter run                          # 运行
flutter test                         # App 层测试
cd packages/vaultly_core && dart test   # 核心包测试
flutter build apk --release --split-per-abi   # Android 发布
```

## 8. 文档索引

完整文档导航见 [docs/README.md](./README.md)；架构决策以
[03-架构与ADR.md](./03-架构与ADR.md) 与 [08-多客户端架构与信任边界.md](./08-多客户端架构与信任边界.md) 为单一事实源。
