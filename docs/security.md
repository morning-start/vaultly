---
project: vaultly
version: 4.0.1
type: security
author: TL
date: 2026-10-31
status: stable
diagrams: [key-hierarchy, unlock-flow, storage-write, backup-envelope]
related: [08-多客户端架构与信任边界.md]
---

# Vaultly - 安全架构文档

> 本文对照 v4.0.1 代码重写（2026-10-31）。安全设计决策的完整推导见
> [ADR-006](./08-多客户端架构与信任边界.md)（R0 原子写 / R1 校验值加固 / R2 DEK/KEK / R3 墓碑）。

## 1. 安全目标

| 目标 | 描述 | 实现机制 |
|------|------|----------|
| 机密性 | 明文只在解锁后的内存中存在 | 字段级 AES-256-GCM；密钥只驻留 secure storage / 内存 |
| 完整性 | 数据篡改可被察觉且拒绝解密 | GCM 认证标签；格式版本闸门 fail-closed |
| 可用性 | 合理的锁定与备份策略 | 渐进式锁定；写前备份；墓碑防同步丢数据 |
| 密钥更换低成本 | 改主密码不重加密数据 | DEK/KEK 两层密钥（§3） |
| 多设备可恢复 | 同一主密码在任何设备可解备份 | 自描述备份信封：KDF 参数随密文走（§5） |

## 2. 威胁模型

| 威胁源 | 攻击向量 | 缓解措施 |
|--------|----------|----------|
| 设备丢失 | 提取本地存储 | flutter_secure_storage（Android Keystore / iOS Keychain）；保险库全量密文 |
| 存储文件泄露 | 离线字典攻击主密码 | Argon2id-id 64MB/3 轮；校验值经 HKDF 域分离（§3.3） |
| 校验值泄露 | 直接爆破 sha256 | v2 校验值来自 Argon2id 输出而非快速哈希；定长时间比较 |
| 恶意 App | 读取沙盒 / 剪贴板嗅探 | 应用沙盒；剪贴板自动清除 |
| iOS 元数据交系统 | 系统凭据身份库中的域名与用户名 | 仅提交 `(域名, 用户名)`，不交密码等秘密；首次启用明示、支持关闭清空（§4.3） |
| 网络截获 | WebDAV 传输窃听 / 服务端窥探 | 端到端加密，服务器只见密文；HTTPS 传输 |
| 云端备份被篡改 | 篡改盐值 / KDF 参数 | 文件头受 GCM 隐式认证，篡改必解密失败（§5） |
| 在线暴力尝试 | 反复试密码 | 渐进式锁定：5 次失败锁 5 分钟，10 次锁 30 分钟（auth_service.dart:35-36） |
| 旧版本降级攻击 | 用旧版本读新格式丢墓碑 | schemaVersion 闸门，高于认知值拒绝读写（§4） |
| 宿主进程被注入（残余风险） | 本机恶意软件窃取内存密钥 | 明示接受：属「本机已被攻破」场景，与 Bitwarden/1Password 同边界 |

## 3. 密钥层次（DEK/KEK 两层，ADR-006 R2）

### 3.1 层次图

```mermaid
graph LR
    P[主密码] --> A["Argon2id-id<br/>64MB / 3 轮 / 4 并行"]
    S[随机盐 32B] --> A
    A --> MS[masterSecret 256-bit]

    MS -- "HKDF-SHA256 域分离" --> K1["authKey<br/>info='vaultly/auth'"]
    MS -- "HKDF-SHA256" --> K2["wrapKey(KEK)<br/>info='vaultly/kek-wrap'"]
    MS -- "HKDF-SHA256" --> K3["keyTag<br/>info='vaultly/key-tag'"]

    DEK[随机 DEK 256-bit] -- "AES-GCM 包装" --> W["vault_dek_wrapped<br/>(secure storage)"]
    K2 --> W
    DEK --> D[保险库数据加密]
```

核心思想：**数据由与主密码无关的随机 DEK 加密，主密码只负责包装 DEK**。
改主密码 = 用新 KEK 重新包装 DEK（毫秒级），不必重加密整个保险库
（[crypto_service.dart](../packages/vaultly_core/lib/src/crypto/crypto_service.dart)）。

### 3.2 Argon2id 参数

| 参数 | 值 |
|------|-----|
| 变体 / 版本 | Argon2id v1.3 |
| 内存成本 | 2^16 KB = 64 MB |
| 迭代次数 | 3 |
| 并行度 | 4 |
| 盐值 | 32 字节随机 |
| 输出 | 256 bits |

云端备份可携带自己的强度参数（KdfParams）：旧备份用旧参数仍可解开（webdav_client.dart:11-15）。

### 3.3 HKDF 域分离（RFC 5869）

同一次 Argon2id 输出按用途切分成互不可推导的三把密钥
（crypto_service.dart:20-23）：

| 标签 | 用途 | 说明 |
|------|------|------|
| `vaultly/auth` | 口令校验值 | 见 §3.4 |
| `vaultly/kek-wrap` | 包装密钥（KEK） | 包装/解包 DEK |
| `vaultly/key-tag` | 密钥体系指纹 | 云备份新鲜度检测（§5.3） |

自实现约 20 行，与 RFC 5869 官方测试向量一致（hkdf_test.dart 锁定）。

### 3.4 口令校验值（v2，ADR-006 R1）

- **v2 方案**：`authKey = HKDF(masterSecret, "vaultly/auth")`，定长时间比较
- **废弃旧方案**：`sha256(password‖salt)` —— 快速哈希在安全存储泄露后离线爆破零成本；
  旧校验值在**下次解锁成功时惰性迁移**为 v2 并删除旧值
  （auth_service.dart `_verifyPassword`，auth_verifier_migration_test.dart 锁定行为）
- 解锁成功后 masterSecret 立即用于解包 DEK，之后只保留 DEK 会话密钥

### 3.5 解锁流程

```mermaid
sequenceDiagram
    participant U as 用户
    participant AN as AuthNotifier
    participant AS as AuthService
    participant CS as CryptoService
    participant SS as SecureStorage

    U->>AN: 输入主密码
    AN->>AS: verifyMasterPassword()
    AS->>AS: 检查失败计数与锁定窗口
    alt 锁定中
        AS-->>AN: AuthException(剩余锁定时间)
    else 正常
        AS->>SS: 读盐值 + 校验值
        AS->>CS: Argon2id(password, salt) → masterSecret
        AS->>CS: HKDF(masterSecret,"vaultly/auth") → authKey
        AS->>AS: 定长比较校验值
        alt 校验失败
            AS->>AS: 失败计数+1（5次→锁5分，10次→锁30分）
        else 校验通过
            AS->>SS: 读 vault_dek_wrapped
            AS->>CS: KEK 解包 DEK（GCM 认证失败=密码错误/数据被篡改）
            AS-->>AN: UnlockResult(sessionKey: DEK)
            AN->>AN: 经 SessionKeyBridge 发布给保险库层
        end
    end
```

DEK 不存在（旧版本升级）时走迁移路径：先用 masterSecret 解密数据 → 生成随机 DEK
加密数据 → 包装落盘 → 此后数据由 DEK 加密（auth_service.dart:242 起）。

## 4. 本地存储安全（ADR-006 R0 + R3）

### 4.1 写入加固

| 机制 | 说明 |
|------|------|
| 写前回读校验 | 写入后回读比对，防止静默损坏 |
| 写前备份 | 主数据写入前，旧数据先存 `vault_data.prev` |
| 损坏自动回退 | `vault_data` 读不出来时回退 `vault_data.prev` 并提示 |
| 版本闸门 | `schemaVersion: 3`；高于认知值拒绝读取**和写回**（不回退写 prev） |

存储键：`vault_data` / `vault_data.prev`（保险库密文 JSON）、`vault_dek_wrapped`（包装的 DEK）。
实现见 [vault_service.dart](../lib/features/vault/data/vault_service.dart)。

### 4.2 条目级保护

- **字段级加密**：每类条目有独立加密策略（login / bankCard / secureNote / identity，
  packages/vaultly_core/lib/src/vault/encryption/），非敏感字段（标题等）保持可搜索
- **账号凭据整段加密**：登录条目的 `credentials` 附庸列表（多密码/历史、多 TOTP、
  恢复码、API Key/安全问答等）序列化为 JSON 字符串后，经 AES-256-GCM 加密为
  `credentialsEncrypted` 落盘；明文 `credentials` 字段被移除，不与密文并存。
  v2 旧数据的 `passwordEncrypted` / `totpSecretEncrypted` 仅在读取时解密并抬升为
  附庸，下次保存不再写出
- **墓碑**：删除即打 `deletedAt` 标记，30 天保留，可恢复；彻底删除才抹除
- **解密失败即停**：条目解密失败不保留可疑内存态，避免坏数据覆盖磁盘
- **clear 旗标**：copyWith 提供 clearPassword/clearTotpSecret 等，确保敏感字段能真正置空

### 4.3 iOS 自动填充（Credential Provider，ADR-006 §4.4 / D-015）

| 数据 | 位置 | 内容 | 保护 |
|------|------|------|------|
| 系统凭据身份索引 | `ASCredentialIdentityStore` | `(域名, 用户名)` + recordIdentifier + 展示标题 | 受设备锁保护，但不在 Vaultly 密文内；首次启用时明示 |
| 扩展可见元数据索引 | App Group `group.com.example.vaultly/autofill_index.json` | id / 标题 / 用户名 / 域名 | App Group 沙盒 + 文件保护（首次解锁后可用） |
| 加密密码负载 | App Group `group.com.example.vaultly/autofill_payload.json` | AES-256-GCM 信封：`{version, nonce, ciphertext, tag}` | 明文仅 `{version, passwords:{id: password}}`；密钥独立于主密码 |
| 负载密钥 | 共享 Keychain `com.example.vaultly.autofill` | 32 字节随机密钥 | `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`；仅 App 与扩展的共享 keychain-access-group 可读 |

- **禁止提交系统**：密码、TOTP 密钥/验证码、恢复码、API Key、安全问答、备注等绝不进入 `ASCredentialIdentityStore`。
- **扩展回填**：`CredentialProvider` 只读索引展示候选；用户选中后先通过 `LAContext.deviceOwnerAuthentication`（Face ID / Touch ID / 设备密码），再解密负载并回填。`provideCredentialWithoutUserInteraction` 固定返回 `userInteractionRequired`，不做静默填充。
- **生命周期**：设置中开启需二次确认并展示元数据范围；关闭时删除共享文件与负载密钥并清空系统身份库；保险库锁定只删除加密负载（不暴露密码，保留允许的元数据）；条目变更/解锁/回到前台时重建快照；删除条目通过快照重建同步移除对应身份元数据。
- **签名要求**：Runner 与扩展均需启用 App Groups、Keychain Sharing、AutoFill Credential Provider 能力，且扩展 Bundle ID 必须是宿主 Bundle ID 前缀（当前 `com.example.vaultly` / `com.example.vaultly.CredentialProvider`）。
- **范围限制**：当前仅支持密码填充，不提供 Passkey / 一次性验证码填充（扩展能力声明 `ProvidesOneTimeCodes=false`）。

## 5. 云端备份与同步安全

### 5.1 自描述备份信封（v2）

备份格式为 `EncryptedEnvelope`（crypto_service.dart，`currentVersion`）：
**密钥派生算法、盐值、Argon2 强度与密文写在同一个文件里**——盐值不是秘密，
必须随密文走，否则换设备后同一主密码派生不出同一密钥（4.0.1 修复的跨设备解密失败根因）。

- 文件头受 GCM 隐式认证：篡改盐值或强度参数必然解密失败，不会解出错误数据
- 解密用「主密码 + 文件头 KDF 参数」现场派生；本机参数与文件一致时复用会话密钥
- 传输前 GZIP 压缩（webdav_client.dart）

### 5.2 备份负载与版本闸门

- 负载 v3：`{schemaVersion: 3, exportTime, vault: {entries}}`（含墓碑；外层结构沿用 v2，登录条目为 `credentials` 附庸）
- 读取时版本高于认知值（当前支持到 3）→ `BackupVersionException`，**不解析不写回**（fail-closed）
- 单条解不开的条目计数并告知用户，不静默跳过
- 升级后不可降级回旧版本（v1 读不懂墓碑，v2 读不懂 `credentials` 附庸结构，均由版本闸门 fail-closed 拦下）

### 5.3 云备份过期检测

改主密码后，云端旧备份只有旧密码能解开。检测机制
（[crypto_service.dart:114-120](../packages/vaultly_core/lib/src/crypto/crypto_service.dart)）：

- 上传时记录 `keyTag = base64(HKDF(masterSecret, "vaultly/key-tag"))` —— 不可逆指纹
- 指纹**必须从 masterSecret 派生而不能基于落盘校验值**：校验方案升级时
  基于校验值的指纹会变，导致升级当天全设备误报
- 同步页比对本地与云端指纹，不一致时显示警示卡 +「用当前主密码重新上传」一键操作

### 5.4 合并安全

多设备合并（vault_merge.dart）：LWW + 确定性裁决（时间戳相同：墓碑优先 → 内容指纹
`jsonEncode(toJson)` 比较）。没有墓碑时，任何合并都会让别处删掉的条目复活；
确定性裁决消除两台设备交替同步的状态抖动。

## 6. 会话与访问控制

| 机制 | 实现 |
|------|------|
| 自动锁定 | AutoLockActivityListener 全局监听用户活动与生命周期，闲置可配置分钟后锁定 |
| 锁定即清密钥 | 锁定清除 VaultService 的密钥引用；锁定态拒绝一切解密 |
| 生物识别 | local_auth（Face ID / 指纹），凭据桥经 secure storage，可随时关闭 |
| 失败锁定 | 5 次失败短锁 5 分钟，10 次长锁 30 分钟（常量 auth_service.dart:35-36） |
| 剪贴板 | 复制的敏感值自动清除 |
| 版本号 | 构建时 `--dart-define=APP_VERSION` 注入，不硬编码 |

## 7. 边界与后续

- **桌面宿主 / 浏览器扩展**（规划中）：密钥永不出宿主进程、扩展只做 DOM 识别与填充、
  按 ADR-006 §2 的 9 条硬规则执行；宿主必须复用 App 的失败计数与锁定策略，
  不得提供更快的密码猜测通道
- **不做 Web 版客户端**：浏览器内无法保证密钥边界（ADR-006 §0）
- **R2b（待做）**：生物识别硬件绑定（KEK 绑定安全硬件），见 [06-风险与依赖.md](./06-风险与依赖.md)

## 8. 安全相关测试

| 测试 | 锁定的行为 |
|------|-----------|
| packages/vaultly_core/test/crypto_service_test.dart | 加密往返、GCM 认证 |
| packages/vaultly_core/test/hkdf_test.dart | HKDF 与 RFC 5869 测试向量一致 |
| packages/vaultly_core/test/encryption_strategy_test.dart | 字段级加密策略 |
| packages/vaultly_core/test/backup_envelope_test.dart / backup_payload_test.dart | 信封与负载版本闸门 |
| packages/vaultly_core/test/tombstone_merge_test.dart | 墓碑合并确定性 |
| test/dek_key_hierarchy_test.dart | DEK/KEK 层次 |
| test/auth_verifier_migration_test.dart | 校验值 v1→v2 惰性迁移 |
| test/vault_atomic_write_test.dart | 原子写与损坏回退 |
| test/backup_freshness_test.dart | 云备份过期指纹检测 |
