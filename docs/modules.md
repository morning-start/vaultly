---
project: vaultly
version: 4.0.1
type: module-reference
date: 2026-10-31
status: stable
supersedes: modules.md（v2.4.1 版，全部入口路径已漂移，勿再引用）
related:
  - 03-架构与ADR.md（ADR-001~005）
  - 08-多客户端架构与信任边界.md（ADR-006，R0~R4 已落地）
---

# Vaultly 模块参考（v4.0.1）

> 本文按 2026-10 真实代码结构撰写，所有路径均已逐一核实存在。
> 代码为 **feature-first 分层**（Riverpod + GoRouter），不再存在
> `lib/core/crypto/services/` 这类旧路径；类路径以本文为准。
> 领域规则不在本文展开，见 ADR-001~006。

## 1. 总览

- 技术栈：Flutter + Riverpod（StateNotifier）+ GoRouter + flutter_secure_storage。
- `lib/` 共 70 个 dart 文件；核心领域规则抽到 `packages/vaultly_core/`
  （纯 Dart，零 Flutter 依赖，ADR-006 R4）。
- 本地存储格式 `schemaVersion: 2`（含墓碑），云端备份负载 `v2`；
  读取侧 fail-closed，升级后不可降级回 v4.0.1 及更早版本。
- 两条底线：无服务器（BYO WebDAV）、字段级端到端加密（DEK/KEK 两层密钥，R2）。

```
lib/
├── main.dart                     # 入口：ProviderScope + AutoLockActivityListener + MaterialApp.router
├── core/
│   ├── app_info.dart             # 版本号（构建期 --dart-define=APP_VERSION 注入）
│   ├── routes/app_router.dart    # GoRouter + AuthStatus 路由守卫
│   └── services/auto_lock_service.dart  # 闲置自动锁定（5/15/30 分钟）
├── features/
│   ├── auth/       （data / domain / presentation）
│   ├── vault/      （data / domain / presentation + widgets/entry_forms/）
│   ├── sync/       （data / domain / presentation）
│   ├── tools/      （服务 + presentation）
│   ├── autofill/   （iOS 自动填充快照/同步 + 平台通道）
│   └── settings/   （presentation + providers）
├── shared/widgets/               # 11 个通用组件 + widgets.dart barrel
└── ui/theme/                     # AppTheme / AppTokens / VaultlyColors + theme.dart barrel
```

## 2. 模块依赖图

```mermaid
graph TD
    MAIN[main.dart] --> ROUTES[core/routes<br/>app_router.dart]
    MAIN --> THEME[ui/theme]
    MAIN --> SETTINGS_P[settings/presentation<br/>settings_providers]
    MAIN --> ALP[auth/presentation<br/>auto_lock_providers]
    MAIN --> AUTOFILL[autofill<br/>快照/同步 + MethodChannel]

    ROUTES --> AUTH_P[auth/presentation<br/>页面 + auth_providers]
    ROUTES --> VAULT_P[vault/presentation]
    ROUTES --> TOOLS_P[tools/presentation]
    ROUTES --> SETTINGS[settings/presentation]
    ROUTES --> SYNC_P[sync/presentation]
    ROUTES --> THEME

    AUTH_P --> AUTH_D[auth/domain<br/>auth_notifier / auth_state]
    AUTH_D --> AUTH_SVC[auth/data<br/>auth_service / biometric_service]
    AUTH_SVC --> CORE[vaultly_core]

    VAULT_P --> VAULT_N[vault/domain<br/>vault_notifier]
    VAULT_N --> VAULT_SVC[vault/data<br/>vault_service]
    VAULT_SVC --> CORE
    VAULT_P -->|"唯一耦合点：SessionKeyBridge"| AUTH_P

    SYNC_P --> SYNC_ORCH[sync/domain<br/>sync_orchestrator]
    SYNC_ORCH --> WEBDAV[sync/data<br/>webdav_client / config_repository]
    WEBDAV --> CORE

    TOOLS_P --> TOOLS_SVC[tools 服务<br/>generator/policy/totp/clipboard/ocr]

    SETTINGS -.->|"authLockBridge 回调注入"| ROUTES
```

依赖规则（违反即架构回退）：

1. **auth 不 import vault**。密钥生命周期经 `SessionKeyBridge` 依赖倒置传递
   （见 §3.3）；`vault/presentation` → `auth/presentation/auth_providers.dart`
   是两个 feature 之间唯一允许的耦合点。
2. **settings 不反向 import auth**。设置页的「立即锁定」经
   `auth_lock_bridge.dart` 注入回调实现。
3. 平台相关（secure_storage / Riverpod / WebDAV 网络 / UI）一律留在 App 侧；
   「离开平台通道还能活」的正确性逻辑一律进 `vaultly_core`。

## 3. 认证模块 `lib/features/auth/`

| 文件 | 职责 |
|---|---|
| `data/auth_service.dart` | 纯业务逻辑（无状态）。凭证体系 v2：Argon2id 派生 masterSecret → HKDF 域分离出校验值 `master_verifier`、KEK、`master_key_tag` 指纹；DEK 包装存取（`vault_dek_wrapped`）；旧 sha256 校验值（`master_password_hash`）解锁后就地升级并删除；防爆破（5 次锁 5 分钟 / 10 次锁 30 分钟）；改密 = 重新包装 DEK，数据密文不动 |
| `data/biometric_service.dart` | local_auth 封装：可用性检测、图标选择、authenticate |
| `domain/auth_notifier.dart` | `StateNotifier<AuthState>`。内存持有两把密钥：`encryptionKey`（= DEK，本地字段加密）与 `backupKey`（= masterSecret，云端备份加密，生物识别会话也持有它以满足 R2 能力矩阵）；明文 `masterPassword` 仅内存态；DEK 迁移编排（ensureDek → keyMigrator → 失败回滚 clearWrappedDek） |
| `domain/auth_state.dart` | `AuthState`（copyWith）+ `sealed class AuthStatus`：loading / unlocked / locked / needsSetup 四态不可重叠，是路由守卫的输入 |
| `presentation/auth_providers.dart` | 服务与 Notifier 的 Provider 装配 + **SessionKeyBridge**（见 §3.3） |
| `presentation/auto_lock_providers.dart` | `AutoLockActivityListener` 与自动锁定的 Riverpod 接线 |
| `presentation/` 页面 | splash_page / setup_password_page / unlock_page / biometric_settings_page |

生物识别现状（R2b 登记未做）：安全存储 `biometric_encryption_key` 存的是
**masterSecret**（非硬件绑定），受系统 keystore/keychain 保护，与升级前保护级别相同。

### 3.3 SessionKeyBridge（auth ↔ vault 依赖倒置，核实于 `auth_providers.dart:21-89`）

- `SessionKeyBridge`：auth 侧 `publish()/recache()/revoke()` 写入，
  vault 侧 `onPublished()/onRevoked()/onMigrate()` 消费；缓存密钥以补偿
  「provider 晚于首次发布被 watch」的时序竞争。
- 接线在 `vault/presentation/vault_providers.dart`：发布 → 未加载则 `unlock(key)`、
  已加载则 `rotateKey(key)`；回收 → `lock()`；迁移 → `await unlock(oldKey)` 后
  `rotateKey(newKey)`（必须等待完成，否则「数据没加载完就重加密」→ 空列表覆盖磁盘）。
- 另一座桥 `lib/features/settings/presentation/auth_lock_bridge.dart`
  （9 行 `StateProvider<void Function()>`）：settings 的锁定动作经它调用
  `AuthNotifier.lock()`；真实实现在 `core/routes/app_router.dart` 的
  `appRouterProvider` 里以微任务注入——**不是**其注释所称的 main.dart。

### 3.4 密钥层次与安全存储键清单

```
masterSecret = Argon2id(password, salt)                        // 主密码派生，32B
authKey      = HKDF(masterSecret, info:"vaultly/auth")         // 落盘做校验
kek          = HKDF(masterSecret, info:"vaultly/kek-wrap")     // 包装 DEK
keyTag       = HKDF(masterSecret, info:"vaultly/key-tag")      // 备份过期检测
DEK          = 随机 32B，加密本地全部敏感字段
backupKey    = masterSecret 本身（云端备份加密，别的设备凭主密码可解）
```

| 安全存储键（AuthService 常量） | 内容 |
|---|---|
| `master_verifier` | authKey（base64），解锁时定长时间比较 |
| `master_key_tag` | keyTag，与 `lastUploadKeyTag` 比对判断云端备份是否过期 |
| `master_salt` / `master_kdf_params` | Argon2id 盐与参数（盐单独存一份兼容旧读取路径） |
| `vault_dek_wrapped` | AES-GCM(DEK, KEK) 的 EncryptedData JSON |
| `biometric_encryption_key` | masterSecret（R2b 硬件绑定未做） |
| `failed_attempts` / `locked_until` | 防爆破计数与锁定截止时间 |
| `master_password_hash` | 【遗留】sha256 旧校验值，迁移成功后删除，不可回退 |
| `vault_data` / `vault_data.prev` | （VaultService）schemaVersion:2 密文负载 / 写前备份 |
| `webdav_url` 等 | （SyncConfigRepository）连接配置、last_sync、last_upload_key_tag |

### 3.5 解锁与 DEK 迁移时序（R2 核心链路）

```mermaid
sequenceDiagram
    participant UI as UnlockPage
    participant AN as AuthNotifier
    participant AS as AuthService
    participant B as SessionKeyBridge
    participant VN as VaultNotifier
    participant VS as VaultService

    UI->>AN: unlock(password)
    AN->>AS: verifyMasterPassword(password)
    AS-->>AN: UnlockResult(sessionKey=DEK|masterSecret, needsDekMigration)
    AN->>B: publish(sessionKey)
    B->>VN: onPublished → unlock(key)（未加载）或 rotateKey(key)（已加载）
    VN->>VS: setEncryptionKey + loadVault（主区损坏自动回退 .prev）
    Note over AN,VS: needsDekMigration=true 时（升级前的旧安装）
    AN->>AS: ensureDek(masterSecret)（先落盘包装好的 DEK）
    AN->>B: migrateTo(masterSecret, dek)（必须 await）
    B->>VN: onMigrate → await unlock(oldKey) 后 rotateKey(newKey)
    VN->>VS: rekeyTo(dek)（失败则 clearWrappedDek 回滚，旧体系仍可读）
```

## 4. 保险库模块 `lib/features/vault/`

| 文件 | 职责 |
|---|---|
| `data/vault_service.dart` | **纯 Repository**（单例）。密文落盘 `vault_data` + 写前备份 `vault_data.prev`，`schemaVersion: 2`；写序 = 回读校验 → 留 .prev → 写主区（任一步失败不破坏主区）；版本闸门 fail-closed（高于本版拒绝解析且**禁止写回**，也不回退 .prev）；主区损坏自动回退 .prev 并置 `recoveredFromPrevious` 供 UI 提示。条目级方法：`addEntry / updateEntry / deleteEntry（打墓碑）/ restoreEntry / purgeEntry / purgeAllTrashed / purgeExpiredTombstones / replaceAllEntries / rekeyTo`，另有 `getEntry / getAllEntries / toggleFavorite` |
| `domain/vault_notifier.dart` | `StateNotifier<VaultState>`，应用内唯一条目数据源。`VaultState` 区分 `entries`（活跃条目，展示用）与 `allEntries`（含墓碑，持久化/合并/上传用）；`revision` 递增驱动派生 Provider 缓存失效；`_mutate` 统一包装写操作：失败即用**含墓碑的全量快照**回滚服务层 |
| `domain/folder.dart` | **死代码**：`Folder` 模型，全仓零 import（已 grep 核实），仅待删 |
| `presentation/vault_providers.dart` | 查询语义全部由 Provider 派生：`vaultEntriesProvider`、`vaultSearchProvider`（BasicSearchStrategy + 按类型策略，来自 vaultly_core）、`vaultFavoritesProvider`、`vaultTagsProvider`、`vaultStatsProvider`、`vaultEntryByIdProvider.family` 等 |
| `presentation/` 页面 | vault_page / add_entry_page / entry_detail_page / favorites_page / trash_page |
| `presentation/widgets/entry_forms/` | ADR-005 拆分的四类表单分区（login / bank_card / secure_note / identity）+ 共享 `entry_form_controllers.dart`；widgets/ 下另有 entry_card_widget、type_picker、totp_pill、empty_state、error_state |

边界：条目模型（`VaultEntry` 不可变 + copyWith/==）、字段级加密策略、墓碑规则、
搜索策略、合并规则全部在 `vaultly_core`（§9），App 侧只做编排与持久化。
删除语义 = `deletedAt` 墓碑 + 刷新 `updatedAt`（防 LWW 撤销删除），保留期固定
30 天（`kTombstoneRetention`，不可配置）。

### 4.1 状态与方法面（以代码为准）

`VaultState`（`vault_notifier.dart`）：

| 字段 | 说明 |
|---|---|
| `isLoaded` | 是否完成首次加载（决定 publish 走 unlock 还是 rotateKey） |
| `revision` | 写操作序号，派生 Provider 依赖它做缓存失效 |
| `entries` | 活跃条目只读快照（不含墓碑），界面用 |
| `allEntries` | 全量条目只读快照（含墓碑），持久化 / 合并 / 上传用 |
| `recoveredFromBackup` | 本次加载是否从 `.prev` 恢复（UI 明确提示） |
| `error` | 最近一次操作错误（`AppException.message` 优先） |

`VaultNotifier` 公开方法：`unlock` / `rotateKey` / `reload` / `lock` /
`addEntry` / `updateEntry` / `deleteEntry` / `restoreEntry` / `purgeEntry` /
`purgeAllTrashed` / `purgeExpiredTombstones` / `replaceAllEntries` /
`toggleFavorite` / `clearError`。全部写操作经 `_mutate` 包装：
失败 → 用**含墓碑的全量** `service.entries` 快照 `replaceAllEntries` 回滚，
避免内存与磁盘不一致（回滚本身失败则留待下次加载自磁盘恢复）。

## 5. 同步模块 `lib/features/sync/`

| 文件 | 职责 |
|---|---|
| `domain/sync_orchestrator.dart` | 编排器：`sync()` 按模式路由——**auto / manual / uploadOnly 的实际语义均为「上传备份」**（ADR-004：`_twoWaySync` 字段级合并未实现，TODO 标注，真双向另立需求）；仅 `downloadOnly` 走下载。维护 `SyncState` 广播流、keyTag 过期检测 `isRemoteBackupStale`（改密后提示云端备份需重传） |
| `data/webdav_client.dart` | 纯网络客户端（webdav_client 包）：固定 AES-256-GCM 加密 + GZIP 压缩，「自描述信封」——KDF 参数写进备份文件头，任何设备凭主密码即可恢复；远端固定 `vaultly/` 目录 |
| `data/sync_config_repository.dart` | 配置持久化（secure storage：url / username / password、lastSync、`lastUploadKeyTag`，指纹方案 v2）+ 30 秒内存缓存 |
| `domain/sync_models.dart` | `SyncConfig`（copyWith/JSON）、`SyncMode`（枚举注释明示 auto/manual 当前 = 上传备份）、`SyncState` / `SyncResult` / `WebDAVException` |
| `presentation/` | webdav_sync_page / webdav_config_page / sync_providers |

边界：同步读**含墓碑的 `allEntries`**（误读活跃列表会让删除无法传播、条目复活）；
备份负载 v2 结构（`vault.entries` 嵌套键）与版本闸门（`BackupVersionException`
中止而非兜底上传）在 vaultly_core 的 `backup_payload.dart`；合并规则在
`vault_merge.dart`（C5 确定性）。备份加密用 `backupKey`（masterSecret 派生），
**不是** DEK——两把密钥的区分见 §3。

## 6. 工具模块 `lib/features/tools/`

| 文件 | 职责 |
|---|---|
| `password_generator.dart` | 随机密码生成（`Random.secure`，保证每类字符至少出现一次）+ 易读密码变体（排除混淆字符） |
| `password_policy.dart` | 主密码复杂度校验（长度 8–128、字符类、常见密码 / 重复 / 连续字符检查） |
| `totp_service.dart` | TOTP/HOTP（基于 `package:crypto` 的 HMAC），`otpauth://` URI 解析与生成 |
| `clipboard_service.dart` | 单例；复制敏感数据默认 30 秒后自动清空剪贴板 |
| `ocr_service.dart` | 银行卡 OCR（google_mlkit_text_recognition + image_picker）：卡号 / 持卡人 / 有效期提取 |
| `presentation/` | tools_page、password_generator_dialog / password_generator_panel、password_strength_indicator、password_suggestions_widget |

边界：纯工具层，不依赖任何 feature；密码策略被表单与生成器共用；
TOTP 供条目详情展示（`vault/presentation/widgets/totp_pill.dart` 消费）。

## 7. 设置模块 `lib/features/settings/`

| 文件 | 职责 |
|---|---|
| `settings_providers.dart` | `SettingsState`（themeMode / autoLockMinutes / clipboardAutoClear），SharedPreferences 持久化；`settingsProvider` 驱动 main.dart 主题 |
| `presentation/settings_page.dart` | 设置中心（主题、自动锁定、生物识别入口、WebDAV 跳转、回收站入口、版本展示） |
| `presentation/auth_lock_bridge.dart` | 锁定动作桥（见 §3.3） |

边界：不 import 任何其他 feature；对 auth 的能力全部经桥回调获得，
依赖方向保持单向。

## 8. 应用骨架 `lib/core/` 与呈现层

- `main.dart`（48 行）：`ProviderScope` → `AutoLockActivityListener`
  （全局闲置监听）→ `MaterialApp.router`（light/dark 主题由 `settingsProvider`
  驱动，zh_CN / en_US 本地化）。
- `core/routes/app_router.dart`（418 行）：GoRouter + `AuthStatus` 状态机守卫
  （loading 只许停留 `/`；locked 只许 `/unlock`；needsSetup 只许 `/setup`；
  unlocked 时认证页重定向 `/vault`）；`StatefulShellRoute.indexedStack` 底部四 Tab
  （/vault /favorites /tools /settings，各 Tab 状态独立保持），毛玻璃
  `_GlassTabBar`；全屏路由 /add /entry/:id /entry/:id/edit /trash /webdav
  /webdav/config；fade / slide 页面过渡。
- `core/services/auto_lock_service.dart`：纯逻辑闲置计时（5/15/30 分钟档位），
  到期触发 `onLockRequested` 回调，无 UI / 状态库依赖。
- `core/app_info.dart`：版本号唯一来源是构建期 `--dart-define=APP_VERSION`
  （取触发构建的标签名），未注入显示「开发版」，杜绝硬编码假版本号。
- `ui/theme/`：`app_theme.dart`（light/dark ThemeData）、`tokens.dart`
  （`AppTokens` 设计令牌）、`vaultly_colors.dart`（`VaultlyColors` + colorScheme
  扩展如 `.login` / `.tabBar` / `.hairline`）；`theme.dart` 为统一 barrel。
- `shared/widgets/`：11 个通用组件（app_toast、confirm_dialog、custom_text_field、
  field_row、loading_button、mono_text、section_card、section_header、
  secure_text_field、type_badge、vault_dial）；`widgets.dart` barrel 导出其中
  10 个——`vault_dial.dart` 未入 barrel，由 auth 的 splash / setup / unlock
  页面按路径直接引用。

## 9. 核心包 `packages/vaultly_core/`

纯 Dart 领域包，**零 Flutter 依赖**（只允许 dart:io / dart:convert /
dart:typed_data 与纯 Dart 三方包）。App / 桌面宿主（P6 daemon）/ CLI 必须共用
这一份实现，任何一方私改规则都会造成多端行为分叉。App 侧一律
`package:vaultly_core/vaultly_core.dart`（barrel）导入，core 内部相对导入。
`cd packages/vaultly_core && dart test` 可独立验证。

| 子目录 | 内容 |
|---|---|
| `src/crypto/crypto_service.dart` | AES-256-GCM、Argon2id（KdfParams）、HKDF（RFC 5869 自实现，带官方向量测试）、DEK 生成/包装（wrapKey / unwrapKey / deriveWrapKey）、备份信封 EncryptedEnvelope |
| `src/exceptions/app_exception.dart` | 跨层异常契约（Auth / Vault / Sync / WebDAV / Backup 异常整份迁入，避免「两边都能抛、两边都不接」） |
| `src/vault/` | `vault_entry.dart`（不可变模型 + copyWith / == / withUpdatedTimestamp，ADR-003）、`entry_codec.dart`（parseVaultEntry / entryTypeFromJson，共享 base 解析）、`vault_tombstone.dart`（markEntryDeleted / clearEntryDeletion / pruneExpiredTombstones / kTombstoneRetention）、`encryption/` 6 个文件（entry_encryption_strategy 接口 + field_based_encryption_strategy 公共基类 + login / bank_card / secure_note / identity 四个具体策略）、`search/entry_search_strategy.dart`（BasicSearchStrategy + SearchStrategyFactory） |
| `src/sync/` | `vault_merge.dart`（确定性 LWW：同 updatedAt 时墓碑优先 → 内容指纹裁决，结果与参数顺序无关，C5）、`backup_payload.dart`（备份 v2：`vault.entries` 嵌套键 + schemaVersion 闸门 fail-closed） |

## 10. 与 v2.4.1 文档的路径对照（旧 → 新）

旧版 modules.md（v2.4.1）的全部 `lib/core/...` 路径均已失效，对照如下
（旧路径取自 git 历史中的原文）：

| v2.4.1 文档（已失效） | v4.0.1 实际路径 |
|---|---|
| `lib/core/crypto/services/auth_service.dart` | `lib/features/auth/data/auth_service.dart` |
| `lib/core/crypto/services/crypto_service.dart` | `packages/vaultly_core/lib/src/crypto/crypto_service.dart` |
| `lib/core/models/vault_entry.dart` | `packages/vaultly_core/lib/src/vault/vault_entry.dart` |
| `lib/core/models/sync_models.dart` | `lib/features/sync/domain/sync_models.dart` |
| `lib/core/providers/auth_provider.dart` | `lib/features/auth/presentation/auth_providers.dart` |
| `lib/core/providers/webdav_provider.dart` | `lib/features/sync/presentation/sync_providers.dart` |
| `lib/core/services/vault_service.dart` | `lib/features/vault/data/vault_service.dart` |
| `lib/core/services/biometric_service.dart` | `lib/features/auth/data/biometric_service.dart` |
| `lib/core/services/webdav_service.dart` | `lib/features/sync/domain/sync_orchestrator.dart` + `data/webdav_client.dart`（编排 / 网络已拆分） |
| `lib/core/services/clipboard_service.dart`、`totp_service.dart` | `lib/features/tools/` 下同名文件 |
| `lib/core/utils/password_generator.dart`、`password_policy.dart` | `lib/features/tools/` 下同名文件 |
| `lib/core/services/auto_lock_service.dart` | `lib/core/services/auto_lock_service.dart`（此路径未变） |

## 11. 测试与路由清单

**测试**（App 侧 `test/`：10 个顶层文件 + `helpers/mock_secure_storage.dart`）：
auth_service_test、auth_verifier_migration_test（校验值就地升级）、
dek_key_hierarchy_test、vault_atomic_write_test（写前备份 + 回读校验故障注入）、
vault_service_baseline_test、vault_tombstone_test、trash_page_test、
backup_freshness_test（keyTag 方案兼容）、webdav_sync_stale_notice_test、
widget_test。core 包另有 8 个测试文件（hkdf / crypto_service /
encryption_strategy / vault_entry_baseline / vault_merge / tombstone_merge /
backup_envelope / backup_payload）。

**路由**：`/`（splash）、`/setup`、`/unlock`、`/vault`、`/favorites`、`/tools`、
`/settings`（嵌套 `/settings/biometric`）、`/add`（?type= 预选条目类型）、
`/entry/:id`、`/entry/:id/edit`、`/trash`、`/webdav`、`/webdav/config`。
