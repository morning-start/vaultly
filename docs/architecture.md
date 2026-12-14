---
project: vaultly
version: 4.0.1
type: architecture
author: TL
date: 2026-10-31
status: stable
supersedes: 2026-06 自动生成版（类路径已漂移，删除）
related: [03-架构与ADR.md, 08-多客户端架构与信任边界.md]
---

# Vaultly - 系统架构

> 本文档是当前架构的**摘要**。架构决策的推导过程、备选方案与验收标准以
> [ADR 文档](./03-架构与ADR.md)（ADR-001~005）和
> [ADR-006](./08-多客户端架构与信任边界.md)（多客户端与信任边界）为单一事实源。
> 旧版 architecture.md（2026-06 自动生成）类路径全部漂移，已废弃删除。

## 1. 架构总览

Vaultly 采用 **feature-first 分层**：按业务特性切分目录，每个 feature 内部再分
data / domain / presentation 三层；与具体业务无关的正确性逻辑（加密、模型、合并规则）
下沉到纯 Dart 包 `packages/vaultly_core`。

```
┌────────────────────────────────────────────────────────────────┐
│  表现层    features/*/presentation（页面 + 组件）                │
│            shared/widgets（跨 feature 通用组件）                 │
│            ui/theme（设计令牌 / 明暗主题）                        │
├────────────────────────────────────────────────────────────────┤
│  状态层    Riverpod Notifier（auth / vault / sync / settings）  │
│            查询语义全部由 Provider 派生，Service 不做查询         │
├────────────────────────────────────────────────────────────────┤
│  领域层    packages/vaultly_core（纯 Dart，零 Flutter 依赖）     │
│            crypto │ vault 模型+加密策略 │ sync merge+备份负载    │
├────────────────────────────────────────────────────────────────┤
│  数据层    features/*/data（Service / Repository / Client）     │
│            flutter_secure_storage（密钥+保险库，原子写+写前备份）  │
└────────────────────────────────────────────────────────────────┘
```

## 2. 模块依赖图

```mermaid
graph TB
    subgraph Presentation["表现层"]
        Pages[features/*/presentation]
        Shared[shared/widgets]
        Theme[ui/theme]
        Router[core/routes/app_router<br/>AuthStatus 状态机守卫]
    end

    subgraph State["状态层（Riverpod）"]
        AN[AuthNotifier]
        VN[VaultNotifier]
        SO[SyncOrchestrator 编排]
        SP[SettingsProvider]
    end

    subgraph Data["数据层"]
        AS[AuthService<br/>DEK/KEK + 校验值]
        VS[VaultService<br/>纯 Repository + 原子写]
        WC[WebDAVClient]
        BS[BiometricService]
        ALS[AutoLockService]
    end

    subgraph Core["vaultly_core（纯 Dart）"]
        CS[CryptoService<br/>AES-256-GCM / Argon2id / HKDF]
        Model[VaultEntry 体系 + 墓碑]
        Enc[字段级加密策略]
        Merge[VaultMerge + BackupPayload]
    end

    Pages --> AN & VN & SO & SP
    Router --> AN
    AN --> AS & BS
    VN --> VS
    SO --> WC & VS
    ALS --> AN
    AS --> CS
    VS --> CS & Model & Enc
    SO --> Merge
```

**关键边界约束**（详见 ADR）：

- **auth 不 import vault**：认证层只持有/派发密钥材料，保险库通过 Provider 桥接
  （依赖倒置，ADR-001 阶段确立）
- **vault_service 是纯 Repository**：只做 loadVault / saveVault / add / update /
  delete / replaceAll + 原子写；查询语义（搜索、收藏、按类型过滤）全部由
  Provider 从内存条目派生（ADR-002）
- **领域模型不可变**：所有变更经 `copyWith` 生成新实例，内存态无共享可变引用（ADR-003）
- **vaultly_core 禁止 Flutter 依赖**：App / 桌面宿主 / CLI 必须共用同一份规则实现，
  任何一端私改（如 merge 的 LWW 细节）即视为多端分叉事故（ADR-006 R4）

## 3. 认证与密钥层次

详见 [security.md](./security.md) §3-4。速览：

```
主密码 ──Argon2id(64MB/3轮)──▶ masterSecret
                                  │ HKDF 域分离
                    ┌─────────────┼──────────────┐
                    ▼             ▼              ▼
              authKey(校验值)  wrapKey(包装DEK)  key-tag(备份指纹)
                                  │ unwrap
                    随机 DEK ◀─────┘
                    数据加密全部由 DEK 承担；改主密码只重新包装 DEK
```

解锁流程：`UnlockPage → AuthNotifier → AuthService.verifyMasterPassword →
校验值定长比较（v2: Argon2id+HKDF；旧 sha256 校验值惰性迁移删除）→ 解包 DEK →
sessionKey 注入 VaultService`。失败计数与锁定策略（5 次/5 分钟、10 次/30 分钟）
在 AuthService 内实现，宿主复用同一策略（ADR-006 硬规则 8）。

## 4. 存储层

| 存储 | Key / 格式 | 说明 |
|------|-----------|------|
| Secure Storage | `vault_data` / `vault_data.prev` | 保险库全量 JSON，`schemaVersion: 2`；写前回读校验 + 写前备份，主数据损坏自动回退（ADR-006 R0） |
| Secure Storage | `vault_dek_wrapped` | 被包装的 DEK |
| Secure Storage | 校验值 / 生物识别桥 | Argon2id+HKDF 校验值；旧 `master_password_hash` 迁移后删除 |
| 云端（WebDAV） | 备份信封 v2 | 自描述（KDF 参数+盐在文件头，GCM AAD 保护）；负载 `{schemaVersion:2, exportTime, vault:{entries}}` |

**版本闸门**：本地与云端读取时校验 `schemaVersion`，高于认知值一律拒绝读写并提示升级
（fail-closed）；升级后不可降级回 v4.0.1 及更早版本。

## 5. 同步架构

`SyncOrchestrator` 编排 WebDAV 读写、备份信封构造/解封、合并与陈旧检测：

- **合并规则**（vaultly_core/vault_merge.dart）：LWW，时间戳相同时墓碑优先、
  再按内容指纹裁决 —— 多设备交替同步不抖动
- **墓碑**：删除即 `deletedAt` 标记，参与同步；30 天保留期，打开回收站时清理超期墓碑
- **语义标注**（ADR-004）：当前「双向同步」实为上传备份语义，UI 文案如实标注；
  真双向同步另立需求
- **备份过期检测**：上传时记录密钥体系指纹（HKDF 派生、不可逆），改主密码后
  云端旧备份自动提示「重新上传」

## 6. 表现层

- **导航**：底部 4-Tab（保险库/收藏/工具/设置）ShellRoute；路由守卫基于
  `AuthStatus` 状态机（`core/routes/app_router.dart`）
- **表单拆分**（ADR-005）：AddEntryPage 收敛为骨架，四类条目表单分置
  `presentation/widgets/entry_forms/`（共享 controller bundle）
- **主题**：`ui/theme/tokens.dart` 设计令牌 + `vaultly_colors.dart` 品牌色，
  明暗双主题，等宽字体 JetBrainsMono（本地资产）用于密码/验证码
- **设置中心**：`features/settings` 统一承载同步/生物识别/锁定/回收站/主题等入口

## 7. 测试策略

| 层 | 位置 | 覆盖 |
|----|------|------|
| 核心包 | packages/vaultly_core/test（8 个文件，纯 Dart） | 加密往返、HKDF、墓碑合并、备份信封、条目基线 |
| App 层 | test/（10 个文件） | 原子写、DEK 层次、校验值迁移、备份新鲜度、同步陈旧提示、回收站 UI |

任何重构前先锁行为基线（ADR-001），重构每步全量测试回归。

## 8. 文档地图

| 文档 | 内容 |
|------|------|
| [overview.md](./overview.md) | 项目概览、技术栈、路由 |
| [security.md](./security.md) | 威胁模型、密钥层次、存储安全 |
| [data-models.md](./data-models.md) | 领域模型、备份负载格式、版本闸门 |
| [modules.md](./modules.md) | 模块清单与接口 |
| [03-架构与ADR.md](./03-架构与ADR.md) | ADR-001~005（架构重构专项） |
| [08-多客户端架构与信任边界.md](./08-多客户端架构与信任边界.md) | ADR-006（多客户端，R0-R4 已落地） |
| [05-任务板.md](./05-任务板.md) | 任务跟踪 |
| [ui-redesign-proposal.md](./ui-redesign-proposal.md) | UI 重设计（已实施 P0-P2） |
