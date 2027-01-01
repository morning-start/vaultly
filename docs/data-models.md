---
project: vaultly
version: 4.0.1
type: data-models
author: manual
date: 2026-10-31
status: stable
---

# Vaultly - 数据模型文档

> 本文描述 v4.0.1（2026-10）的真实代码。领域模型自 ADR-003 起全部不可变，
> 核心模型已按 ADR-006 R4 抽入纯 Dart 包 `packages/vaultly_core`（零 Flutter 依赖）。
> 背景阅读：[ADR-003 与早期重构](./03-架构与ADR.md)、
> [ADR-006：多客户端架构与信任边界](./08-多客户端架构与信任边界.md)。

## 1. 模型总览

App 通过 path 依赖引用核心包（`pubspec.yaml`：`vaultly_core: path: packages/vaultly_core`），
导出清单见 `packages/vaultly_core/lib/vaultly_core.dart`。

| 模型 | 归属 | 文件 | 说明 |
|------|------|------|------|
| `VaultEntry` + 4 子类 | vaultly_core | `packages/vaultly_core/lib/src/vault/vault_entry.dart` | 不可变条目模型 |
| `CustomField` / `EntryType` / `CardType` / `FieldType` | vaultly_core | 同上 | 字段与枚举 |
| `VaultBaseData` | vaultly_core | 同上 | fromJson 公共字段包（消重辅助） |
| `AccountCredential` / `CredentialKind` | vaultly_core | `packages/vaultly_core/lib/src/vault/vault_entry.dart` | 账号附庸凭据与类型枚举，内嵌于 `LoginEntry.credentials` |
| 墓碑操作函数 | vaultly_core | `packages/vaultly_core/lib/src/vault/vault_tombstone.dart` | 删除/恢复/过期清除 |
| 条目编解码 | vaultly_core | `packages/vaultly_core/lib/src/vault/entry_codec.dart` | `parseVaultEntry` 统一分发 |
| 加密策略 | vaultly_core | `packages/vaultly_core/lib/src/vault/encryption/` | 字段级加密映射 |
| `VaultMergeResult` / `mergeVaultEntries` | vaultly_core | `packages/vaultly_core/lib/src/sync/vault_merge.dart` | LWW 合并 |
| `BackupPayload` / `BackupContents` / `BackupVersionException` | vaultly_core | `packages/vaultly_core/lib/src/sync/backup_payload.dart` | 备份负载 v2 |
| `EncryptedData` / `KdfParams` / `EncryptedEnvelope` / `KeyMaterial` | vaultly_core | `packages/vaultly_core/lib/src/crypto/crypto_service.dart` | 加密原语与密钥材料 |
| `AppException` 及子类 | vaultly_core | `packages/vaultly_core/lib/src/exceptions/app_exception.dart` | 跨层异常契约 |
| `SyncConfig` / `SyncState` / `SyncResult` 等 | App 层 | `lib/features/sync/domain/sync_models.dart` | 同步域模型 |
| `Folder` | App 层 | `lib/features/vault/domain/folder.dart` | **死代码**，零引用（技术债） |

```mermaid
classDiagram
    class VaultEntry {
        <<immutable>>
        +String id
        +String title
        +DateTime createdAt
        +DateTime updatedAt
        +EntryType type
        +List~CustomField~ customFields
        +List~String~ tags
        +bool isFavorite
        +String? folderId
        +DateTime? deletedAt
        +copyWith() VaultEntry
        +withUpdatedTimestamp() VaultEntry
        +isDeleted bool
    }
    VaultEntry <|-- LoginEntry
    VaultEntry <|-- BankCardEntry
    VaultEntry <|-- SecureNoteEntry
    VaultEntry <|-- IdentityEntry
    VaultEntry *-- CustomField
    VaultEntry o-- VaultTombstoneOps : markEntryDeleted / clearEntryDeletion
    class LoginEntry { +String? username +String? email +String? url +String? notes +List~AccountCredential~ credentials }
    LoginEntry *-- AccountCredential
    class AccountCredential { <<immutable>> +String id +CredentialKind kind +String label +String secret +bool isPrimary +DateTime? archivedAt +String? note +int? totpDigits +int? totpPeriod +String? totpAlgorithm +List~String~ usedRecoveryCodes +DateTime createdAt +DateTime updatedAt }
    class BankCardEntry { +String? cardNumber +String? cardHolderName +int? expiryMonth +int? expiryYear +String? cvv +String? bankName +CardType? cardType }
    class SecureNoteEntry { +String? content +bool isMarkdown }
    class IdentityEntry { +String? firstName +String? lastName +String? middleName +DateTime? birthDate +String? idNumber +String? address +String? phone +String? email }
    class CustomField { <<immutable>> +String name +String value +FieldType type +bool isSecret }
```

## 2. VaultEntry 体系（不可变）

ADR-003 决策：`VaultEntry` 及全部子类为**全 final 字段 + copyWith + ==/hashCode**；
不再存在 `touch()` 这类就地修改方法，时间戳刷新走
`withUpdatedTimestamp()` 返回新实例。

### 2.1 基类 VaultEntry（真实定义节选）

`packages/vaultly_core/lib/src/vault/vault_entry.dart`：

```dart
class VaultEntry {
  final String id;                    // UUID，主键
  final String title;                 // 标题（明文，可搜索）
  final DateTime createdAt;           // 创建时间
  final DateTime updatedAt;           // 最后修改时间（LWW 合并依据）
  final EntryType type;               // 条目类型（持久化里始终是明文）
  final List<CustomField> customFields;
  final List<String> tags;
  final bool isFavorite;
  final String? folderId;

  /// 墓碑标记：非 null 表示已删除（进入回收站），仍参与同步与持久化
  final DateTime? deletedAt;          // ADR-006 R3

  bool get isDeleted => deletedAt != null;

  VaultEntry withUpdatedTimestamp({DateTime? at}) =>
      copyWith(updatedAt: at ?? DateTime.now());

  VaultEntry copyWith({
    String? title, DateTime? updatedAt,
    List<CustomField>? customFields, List<String>? tags,
    bool? isFavorite, String? folderId,
    bool clearFolderId = false,
    DateTime? deletedAt, bool clearDeletedAt = false,
  }) => VaultEntry(/* ... 生成新实例，原实例不变 ... */);
}
```

注意 copyWith 的 `clearFolderId` / `clearDeletedAt` 布尔参数：这是绕开
"null 既是默认值又是目标值" 二义性的惯用法，可空字段置回 null 必须用它。
`==` 基于字段值（子类额外比较自有字段），`hashCode` 用 `Object.hash` 组合。

### 2.2 子类

四个子类同样全 final、带 copyWith / == / hashCode / fromJson / toJson：

| 子类 | type 默认值 | 自有字段（全部 `final`，除标注外均可空） |
|------|------------|------------------------------------------|
| `LoginEntry` | `EntryType.login` | `username` `email` `url` `notes`（String?）+ `credentials`（`List<AccountCredential>`，默认 `const []`） |
| `BankCardEntry` | `EntryType.bankCard` | `cardNumber` `cardHolderName`（String?）`expiryMonth` `expiryYear`（int?）`cvv`（String?）`bankName`（String?）`cardType`（CardType?） |
| `SecureNoteEntry` | `EntryType.secureNote` | `content`（String?）、`isMarkdown`（bool，默认 false） |
| `IdentityEntry` | `EntryType.identity` | `firstName` `lastName` `middleName`（String?）`birthDate`（DateTime?）`idNumber` `address` `phone` `email`（String?） |

`AccountCredential`（不可变）：`id` / `kind` / `label` / `secret` / `isPrimary` /
`archivedAt` / `note` / `totpDigits` / `totpPeriod` / `totpAlgorithm` /
`usedRecoveryCodes`（恢复码中已勾选「使用过」的码值，缺省为空且不写盘）/
`createdAt` / `updatedAt`；`archivedAt != null` 表示历史密码。旧 `password` /
`totpSecret` 不再作为 `LoginEntry` 字段暴露：`LoginEntry.fromJson` 在
`credentials` 为空时通过 `_liftLegacyCredentials` 把旧标量抬升为「当前密码」/
「主验证器」附庸（仅用于读取 v2 旧数据）。

**EntryType / CardType / FieldType / CredentialKind 实际枚举值**（vault_entry.dart 顶部）：

```dart
enum EntryType { login, bankCard, secureNote, identity, custom }
enum CardType { visa, mastercard, amex, discover, jcb, unionPay, other }
enum FieldType { text, hidden, date, url, email, phone, number }
enum CredentialKind { password, totp, recoveryCodes, apiKey, securityQuestion, custom }
```

### 2.3 copyWith 使用示例

```dart
// 修改密码：旧主密码归档、新密码成为主密码，返回新实例（见 rotatePrimaryPassword）
final updated = entry.rotatePrimaryPassword(newCredential, at: DateTime.now());
// 从回收站恢复（等价封装见 vault_tombstone.dart 的 clearEntryDeletion）
final restored = entry.copyWith(clearDeletedAt: true, updatedAt: DateTime.now());
```

## 3. 墓碑与回收站

实现：`packages/vaultly_core/lib/src/vault/vault_tombstone.dart`（ADR-006 R3）。
删除不再物理删除，而是写 `deletedAt` 墓碑并**照常参与同步与持久化**，
30 天后由 `pruneExpiredTombstones` 物理清除（写入本地存储与生成上传负载
都走这一条路径）。

```dart
const Duration kTombstoneRetention = Duration(days: 30); // 暂不可配置

VaultEntry markEntryDeleted(VaultEntry entry, {DateTime? at}) =>
    entry.copyWith(deletedAt: timestamp, updatedAt: timestamp); // 必须同时刷 updatedAt

VaultEntry clearEntryDeletion(VaultEntry entry, {DateTime? at}) =>
    entry.copyWith(clearDeletedAt: true, updatedAt: at ?? DateTime.now());

List<VaultEntry> pruneExpiredTombstones(List<VaultEntry> entries, {DateTime? now});
```

**为什么必须同时刷新 `updatedAt`**：墓碑靠 LWW 传播，只写 `deletedAt` 不动
`updatedAt` 时，其他设备上的旧副本时间戳更新、合并胜出，删除被静默撤销。

App 侧（`lib/features/vault/data/vault_service.dart`）派生三份视图：
`entries`（全部，含墓碑，供持久化/同步）、`activeEntries`（不含墓碑，展示用）、
`trashedEntries`（墓碑，按删除时间倒序，回收站）。

## 4. 自定义字段

`CustomField` 同样不可变，内嵌于任意条目的 `customFields` 列表：

```dart
class CustomField {
  final String name;
  final String value;
  final FieldType type;   // text/hidden/date/url/email/phone/number
  final bool isSecret;    // 是否隐藏显示
}
```

fromJson 解析遇未知 `type` 回退 `FieldType.text`（`firstWhere + orElse`）。

## 5. 文件夹与标签

- **标签**：仅是 `VaultEntry.tags`（`List<String>`），无独立模型。
- **文件夹**：`lib/features/vault/domain/folder.dart` 定义了可变的
  `Folder`（uuid/name/parentUuid/createdAt/updatedAt + `touch()`），
  但**全仓库零引用**——`folderId` 字段存在且可序列化，层级文件夹功能
  尚未接入任何 UI/Service。已登记技术债：该文件是唯一残留的可变模型，
  与 ADR-003 不一致，接入前应先改造为不可变或直接删除。

## 6. 同步相关模型（App 层）

定义在 `lib/features/sync/domain/sync_models.dart`。注意：与旧版文档不同，
`SyncConfig` **没有** `enableEncryption` / `enableCompression` 字段
（负载始终加密，无开关）。

```dart
class SyncConfig {
  final String id;
  final String serverUrl;            // WebDAV 服务器地址
  final String username;
  final String? password;
  final String? appPassword;
  final String remotePath;           // 默认 '/vaultly/'
  final SyncMode syncMode;           // 默认 manual
  final Duration autoSyncInterval;   // 默认 30 分钟
  final bool syncOnChange;           // 默认 false
  final bool syncOnStartup;          // 默认 false
  final bool isEnabled;              // 默认 true
  final DateTime? lastSyncAt;
  final SyncStatus lastSyncStatus;   // 默认 idle
}
```

枚举与状态类：

```dart
enum SyncMode { auto, manual, uploadOnly, downloadOnly }
// 注意（ADR-004）：auto/manual 当前实际语义均为「上传备份」，字段级双向合并未实现

enum SyncStatus { idle, syncing, success, failed, conflict }

enum ConflictType { modifyModify, deleteModify, modifyDelete, addAdd }
enum ConflictResolution { keepLocal, keepRemote, merge, skip }
```

| 类 | 关键字段 | 说明 |
|----|---------|------|
| `SyncState` | status/message/progress/startTime/endTime/added/updated/deleted/conflicts | 便捷属性 `isSyncing`/`isSuccess`/`isFailed`/`hasConflicts` |
| `SyncResult` | success/added/updated/deleted/conflicts/timestamp/errorMessage | 工厂 `success` / `failure` / `withConflicts` |
| `SyncConflict` | entryId/entryTitle/type/localModifiedAt/remoteModifiedAt | 冲突描述 |
| `ConnectionResult` | success/errorMessage/serverInfo | 连接测试结果 |
| `ServerInfo` | serverName/serverVersion/maxFileSize | WebDAV 服务器信息 |
| `SyncHistory` | id/timestamp/success/added/updated/deleted/conflicts/errorMessage | 同步历史，fromJson/toJson |

**合并规则**（vaultly_core，`packages/vaultly_core/lib/src/sync/vault_merge.dart`）：
条目级 LWW——同 ID 比 `updatedAt`，**墓碑同等参与**；时间戳相同时墓碑优先
（删除更保守），再按内容指纹（`jsonEncode(entry.toJson())`，键序固定故确定性）
裁决。`mergeVaultEntries` 是对称纯函数（C5：merge(A,B) == merge(B,A)），
返回 `VaultMergeResult`（entries + remoteAdded/remoteUpdated/remoteDeleted/
remoteRestored/localKept 统计）。不做字段级合并（已知取舍）。

## 7. 备份负载格式：v1/v2/v3

实现：`packages/vaultly_core/lib/src/sync/backup_payload.dart`，
当前 `BackupPayload.currentSchema = 3`。

| | v1（历史格式，仍可读） | v2（ADR-006 R3，仍可读） | v3（账号中心，当前写出） |
|---|---|---|---|
| 外层结构 | `{version: 1, exportTime, entries: [...]}` | `{schemaVersion: 2, exportTime, vault: {entries: [...]}}` | `{schemaVersion: 3, exportTime, vault: {entries: [...]}}`（沿用 v2 外层结构） |
| 墓碑 | 无，删除即物理删除 → 合并会让别处删掉的条目复活 | 含在 `vault.entries` 里（带 `deletedAt`），并已剔除超龄墓碑 | 同 v2，含墓碑并剔除超龄墓碑 |
| 登录条目 | 单值 `password` / `totpSecret` | 同 v1 单值标量 | 改为 `credentials` 附庸列表（落盘时整段加密为 `credentialsEncrypted`） |

**v2 为什么换外层键名（`entries` → `vault.entries`）**：旧版读取只认
`data['entries']` 且 `fromJson` 静默忽略未知字段。若 v2 把墓碑继续写在
同一个 `entries` 键里，旧版会「看不见 deletedAt 却照单全收」，把已删除条目
当正常条目显示、再上传一次就把删除彻底抹掉（ADR-006 §10 F5 记录的事故）。
改成嵌套键后，旧版取 `data['entries']` 得 null，直接报「下载数据为空」并
**拒绝应用**——改不了旧版，但至少让它 fail-closed，不静默损坏数据。
代价：升级当天所有设备必须一起升级（版本窗口规则，见 ADR-006 §5）。

**v3 为什么不换外层键名**：v3 只改登录条目的内层结构（`password`/`totpSecret`
→ `credentials` 附庸列表），外层仍为 `{schemaVersion, exportTime, vault.entries}`；
旧版（认到 `schemaVersion: 2` 为止）读到 `schemaVersion: 3` 时由版本闸门抛
`BackupVersionException` 直接拒绝（fail-closed），不会「尽力解析」。读取 v2/v1
旧备份时，`passwordEncrypted`/`totpSecretEncrypted`（或 v1 明文）解密后由
`LoginEntry.fromJson` 抬升为附庸（见 §8）。

相关类型：

- `BackupVersionException`：备份声明版本 > 支持版本时抛出；调用方必须
  翻译成用户可见错误并中止，绝不能「尽力解析」后写回（C2）。
- `BackupContents`：解析结果 `entries`（含墓碑）/ `schemaVersion` /
  `skipped`（单条解析失败被跳过并计数，UI 必须告知，不能静默吞掉）。

## 8. 本地存储格式 schemaVersion

App 侧 `lib/features/vault/data/vault_service.dart`，
`currentSchemaVersion = 3`（v1 → v2 新增 `deletedAt` 墓碑字段；
v2 → v3 登录条目改为内嵌 `credentials` 附庸列表）。

持久化负载（FlutterSecureStorage key `vault_data`）：

```json
{
  "schemaVersion": 3,
  "entries": [ /* 每条为「策略加密后的条目 JSON」：敏感字段替换为
                 <field>Encrypted 的 EncryptedData 对象，明文字段被移除 */ ],
  "updatedAt": "2026-10-31T00:00:00.000Z"
}
```

要点：

- 写入前先 `pruneExpiredTombstones`，超龄墓碑不落盘、不上传。
- 写入顺序防损：① 序列化后**回读校验**（解不出或条目数不一致即放弃本次保存）；② 当前主数据留作写前备份 `vault_data.prev`；③ 最后才写主存储区。主数据读不出来时自动回退写前备份（`recoveredFromPrevious` 置位供 UI 提示）。
- 加密策略按类型分派：`LoginEncryptionStrategy` / `BankCardEncryptionStrategy` / `SecureNoteEncryptionStrategy` / `IdentityEncryptionStrategy`（custom 无策略），继承 `FieldBasedEncryptionStrategy`，各策略用 `encryptedFieldMap` 声明「原字段名 → 加密字段名」，明文字段一律移除，绝不与密文并存。登录策略中 `credentials` → `credentialsEncrypted`（整段附庸列表的 JSON 字符串加密为单个密文）；`password`/`totpSecret` 映射仅用于解密 v2 旧数据，`getFieldValue` 对这两项返回 null，因此 v3 不再写出。
- v2 → v3 迁移（惰性，读写时完成）：读取 v2 时 `passwordEncrypted` / `totpSecretEncrypted` 解密为明文标量，`LoginEntry.fromJson` 在 `credentials` 为空时将其抬升为「当前密码」/「主验证器」附庸（`isPrimary: true`，TOTP 参数默认 6 位 / 30 秒 / sha1）；下次保存统一写 `schemaVersion: 3`，只输出 `credentials`（加密为 `credentialsEncrypted`），旧标量 `password`/`totpSecret` 与旧密文 `passwordEncrypted`/`totpSecretEncrypted` 均不再落盘。

## 9. 序列化与版本闸门

**统一编解码**：`packages/vaultly_core/lib/src/vault/entry_codec.dart` 的
`parseVaultEntry` 是本地存储与云端备份共用的唯一 `type → 子类` 分发点
（此前在 VaultService 与同步页各写一份，已收敛）：

```dart
VaultEntry parseVaultEntry(Map<String, dynamic> json) =>
    switch (entryTypeFromJson(json)) {
      EntryType.login      => LoginEntry.fromJson(json),
      EntryType.bankCard   => BankCardEntry.fromJson(json),
      EntryType.secureNote => SecureNoteEntry.fromJson(json),
      EntryType.identity   => IdentityEntry.fromJson(json),
      EntryType.custom     => VaultEntry.fromJson(json),
    };
```

缺 `type` 抛 `FormatException`，由调用方决定是整份失败（本地存储，
fail-closed）还是跳过该条（备份导入）。各子类 `fromJson` 通过共享的
`VaultBaseData.fromJson` 解析公共字段（id/title/createdAt/updatedAt/type/
customFields/tags/isFavorite/folderId/deletedAt），再补自有字段。

**版本闸门（fail-closed，C2）**，两处独立实现：

| 位置 | 缺版本 | 版本过高 |
|------|--------|---------|
| 本地存储（vault_service `_decodePayload`） | 视为 v1 旧数据（无墓碑），按默认值读 | 抛 `VaultException.schemaVersionUnsupported`，不解析；置位 `_schemaVersionBlocked` 后**所有写入也被拒绝**（读不懂就不许覆盖） |
| 云端备份（BackupPayload.decode） | 按版本键 `schemaVersion` → `version` 顺序回退，缺省 = 1，回退顶层 `entries` 键 | 抛 `BackupVersionException`，中止操作 |

加密数据结构（vaultly_core，`crypto_service.dart`）：

```dart
class EncryptedData {          // 单字段密文（AES-GCM）
  final String cipherText;     // Base64 密文
  final String iv;             // Base64，12 字节
  final String authTag;        // Base64，16 字节
  final int version;           // 加密协议版本
}

class KeyMaterial {            // Argon2id 派生密钥材料
  final Uint8List key;         // 256 bit
  final Uint8List salt;        // 256 bit
  final String hash;           // 快速验证哈希
  final Uint8List authKey;     // 校验哈希加固（ADR-006 R1）
  final String keyTag;         // 密钥标签
  final String algorithm;      // "argon2id"
  final int version;
}
```

整体信封 `EncryptedEnvelope`（version/format/cipher/kdf/data）携带
`KdfParams`（algorithm/salt/memoryPowerOf2/iterations/parallelism/keyLength/
argon2Version），支持 ADR-006 R2 的 DEK/KEK 密钥层次迁移。

**异常契约**：vaultly_core 的 `app_exception.dart` 定义 `AppException`
基类（message/code/originalError）及 `AuthException` / `CryptoException` /
`VaultException` / `SyncException` / `NetworkException` 子类；
`VaultException` 提供命名工厂（`keyNotSet` / `decryptionFailed` /
`schemaVersionUnsupported` / `writeVerificationFailed` 等），跨层错误一律
走这套类型，不允许裸字符串。
