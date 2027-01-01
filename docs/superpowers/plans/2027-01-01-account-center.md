# 账号中心（附庸凭据）Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把登录条目升级为「账号 + 内嵌附庸凭据」（多密码/历史、多 TOTP、恢复码、其他凭据），本地与备份 schema 升到 v3，并兼容读取 v1/v2 旧数据。

**Architecture:** `EntryType.login` 与持久化 `type` 保持不变，UI 改称「账号」；`LoginEntry` 增加不可变 `credentials: List<AccountCredential>`，整段附庸序列化后作为一个字段级密文 `credentialsEncrypted` 落盘；旧 `password`/`totpSecret` 仅存在于读取兼容层。合并、墓碑、回收站沿用条目级语义。

**Tech Stack:** Flutter 3.38 / Dart 3.10、Riverpod、纯 Dart 核心包 `packages/vaultly_core`、`flutter_test`、`test`。

**依据文档：** `docs/design/08-账号中心设计.md`、`docs/design/06-决策记录.md` D-013/D-014。

---

## File Structure

| 文件 | 职责 |
|---|---|
| `packages/vaultly_core/lib/src/vault/vault_entry.dart` | `CredentialKind`、`AccountCredential`、`LoginEntry.credentials`、主附庸归一化与读取兼容 |
| `packages/vaultly_core/lib/src/vault/encryption/login_encryption_strategy.dart` | 加密 `credentials` 整段 JSON；读取期解密旧标量字段 |
| `packages/vaultly_core/lib/src/vault/search/entry_search_strategy.dart` | 登录搜索覆盖附庸 `label`，不搜 `secret` |
| `packages/vaultly_core/lib/src/sync/backup_payload.dart` | 备份 schema 升 3，兼容解码 v1/v2 |
| `lib/features/vault/presentation/widgets/entry_forms/credential_draft.dart` | 表单态 `CredentialDraft` + `mergeLoginCredentials` 保存合并逻辑 |
| `lib/features/vault/presentation/widgets/entry_forms/entry_form_controllers.dart` | 表单控制器集合：当前主密码 + 附庸草稿列表 |
| `lib/features/vault/presentation/widgets/entry_forms/login_form_section.dart` | 账号表单分区：账号字段/密码/历史/2FA/恢复码/其他凭据 |
| `lib/features/vault/presentation/add_entry_page.dart` | 组装 `LoginEntry` 的 `credentials`；扫码添加 TOTP 落到附庸 |
| `lib/features/vault/presentation/entry_detail_page.dart` | 多 TOTP 卡片、恢复码折叠、其他凭据、历史密码折叠 |
| `lib/features/tools/totp_service.dart` | TOTP 支持 digits/period/algorithm |
| `lib/features/vault/presentation/widgets/totp_pill.dart` | 列表胶囊使用主 TOTP 的参数 |
| `lib/features/vault/presentation/widgets/entry_card_widget.dart` | 列表胶囊改取 `primaryTotp` |
| `lib/features/vault/presentation/vault_page.dart` / `favorites_page.dart` | 右滑复制主密码改取 `primaryPassword` |
| `lib/features/tools/presentation/tools_page.dart` | 密码健康改读活跃密码附庸 |
| `lib/features/vault/data/vault_service.dart` | 本地 `currentSchemaVersion = 3` |
| 测试文件 | 见各任务 Files 列表 |

---

### Task 1: 核心模型与附庸加密（增量，不删除旧字段）

**Files:**
- Modify: `packages/vaultly_core/lib/src/vault/vault_entry.dart`
- Modify: `packages/vaultly_core/lib/src/vault/encryption/login_encryption_strategy.dart`
- Test: `packages/vaultly_core/test/account_credential_test.dart`（新建）

- [ ] **Step 1: 写失败测试**

创建 `packages/vaultly_core/test/account_credential_test.dart`：

```dart
import 'dart:convert';

import 'package:test/test.dart';
import 'package:vaultly_core/vaultly_core.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);

  AccountCredential credential({
    String id = 'c1',
    CredentialKind kind = CredentialKind.password,
    String label = '当前密码',
    String secret = 'P@ss!',
    bool isPrimary = true,
    DateTime? archivedAt,
    int? totpDigits,
    int? totpPeriod,
    String? totpAlgorithm,
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: label,
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    totpDigits: totpDigits,
    totpPeriod: totpPeriod,
    totpAlgorithm: totpAlgorithm,
    createdAt: t0,
    updatedAt: t0,
  );

  LoginEntry login({List<AccountCredential> credentials = const []}) =>
      LoginEntry(
        id: 'acc-1',
        title: 'GitHub',
        createdAt: t0,
        updatedAt: t0,
        username: 'alice',
        credentials: credentials,
      );

  group('AccountCredential 序列化', () {
    test('toJson/fromJson 往返保留全部字段', () {
      final c = credential(
        kind: CredentialKind.totp,
        label: '主验证器',
        secret: 'JBSWY3DPEHPK3PXP',
        totpDigits: 8,
        totpPeriod: 60,
        totpAlgorithm: 'sha256',
      );

      final restored = AccountCredential.fromJson(c.toJson());

      expect(restored, c);
      expect(restored.effectiveTotpDigits, 8);
      expect(restored.effectiveTotpPeriod, 60);
      expect(restored.effectiveTotpAlgorithm, 'sha256');
    });

    test('缺省 TOTP 参数回退 6/30/sha1', () {
      final c = credential(kind: CredentialKind.totp, isPrimary: true);
      expect(c.effectiveTotpDigits, 6);
      expect(c.effectiveTotpPeriod, 30);
      expect(c.effectiveTotpAlgorithm, 'sha1');
    });
  });

  group('LoginEntry.credentials', () {
    test('toJson/fromJson 往返保留多条附庸', () {
      final entry = login(
        credentials: [
          credential(),
          credential(
            id: 't1',
            kind: CredentialKind.totp,
            label: '主验证器',
            secret: 'JBSWY3DPEHPK3PXP',
          ),
          credential(
            id: 'r1',
            kind: CredentialKind.recoveryCodes,
            label: '恢复码',
            secret: 'AAAA-BBBB\nCCCC-DDDD',
            isPrimary: false,
          ),
        ],
      );

      final json = entry.toJson();
      final restored = LoginEntry.fromJson(json);

      expect(restored.credentials, hasLength(3));
      expect(restored.credentials[1].secret, 'JBSWY3DPEHPK3PXP');
      expect(restored.credentials[2].kind, CredentialKind.recoveryCodes);
    });

    test('fromJson 接受解密层给出的 JSON 字符串', () {
      final entry = login(credentials: [credential()]);
      final json = entry.toJson();
      json['credentials'] = jsonEncode(
        entry.credentials.map((c) => c.toJson()).toList(),
      );

      final restored = LoginEntry.fromJson(json);
      expect(restored.credentials.single.secret, 'P@ss!');
    });

    test('旧 v2 JSON（password/totpSecret 标量）读取时抬升为附庸', () {
      final legacyJson = {
        'id': 'acc-1',
        'title': 'GitHub',
        'createdAt': t0.toIso8601String(),
        'updatedAt': t0.toIso8601String(),
        'type': 'login',
        'username': 'alice',
        'password': 'P@ss!',
        'totpSecret': 'JBSWY3DPEHPK3PXP',
      };

      final restored = LoginEntry.fromJson(legacyJson);

      expect(restored.credentials, hasLength(2));
      final pw = restored.credentials.firstWhere(
        (c) => c.kind == CredentialKind.password,
      );
      expect(pw.secret, 'P@ss!');
      expect(pw.isPrimary, isTrue);
      final totp = restored.credentials.firstWhere(
        (c) => c.kind == CredentialKind.totp,
      );
      expect(totp.secret, 'JBSWY3DPEHPK3PXP');
      expect(totp.isPrimary, isTrue);
    });
  });

  group('LoginEncryptionStrategy 加密附庸', () {
    final key = CryptoService.generateKey();

    test('持久化 JSON 不含明文 credentials，只有 credentialsEncrypted', () {
      final entry = login(credentials: [credential()]);

      final encrypted = const LoginEncryptionStrategy().encryptFields(
        entry,
        key,
      );

      expect(encrypted.containsKey('credentials'), isFalse);
      expect(encrypted.containsKey('credentialsEncrypted'), isTrue);
      expect(encrypted['credentialsEncrypted'], isA<Map<String, dynamic>>());
    });

    test('加密 → 解密 → fromJson 恢复附庸', () {
      final entry = login(credentials: [credential()]);
      const strategy = LoginEncryptionStrategy();

      final persisted = strategy.encryptFields(entry, key);
      final data = Map<String, dynamic>.from(persisted);
      strategy.decryptFields(data, key);
      final restored = LoginEntry.fromJson(data);

      expect(restored.credentials.single.secret, 'P@ss!');
    });
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd packages/vaultly_core && dart test test/account_credential_test.dart`
Expected: FAIL（`CredentialKind` / `AccountCredential` 未定义，`LoginEntry` 没有 `credentials` 参数）

- [ ] **Step 3: 在 `vault_entry.dart` 新增枚举与模型**

在文件顶部增加 import：

```dart
import 'dart:convert';
```

在 `enum FieldType` 之后加入：

```dart
/// 账号下附庸凭据的类型。
enum CredentialKind {
  password,
  totp,
  recoveryCodes,
  apiKey,
  securityQuestion,
  custom,
}

/// 账号附庸凭据（不可变）。
///
/// 内嵌于 [LoginEntry.credentials]，随账号整条加密、同步、进回收站。
class AccountCredential {
  final String id;
  final CredentialKind kind;
  final String label;
  final String secret;
  final bool isPrimary;
  final DateTime? archivedAt;
  final String? note;
  final int? totpDigits;
  final int? totpPeriod;
  final String? totpAlgorithm;
  final DateTime createdAt;
  final DateTime updatedAt;

  const AccountCredential({
    required this.id,
    required this.kind,
    required this.label,
    required this.secret,
    this.isPrimary = false,
    this.archivedAt,
    this.note,
    this.totpDigits,
    this.totpPeriod,
    this.totpAlgorithm,
    required this.createdAt,
    required this.updatedAt,
  });

  bool get isArchived => archivedAt != null;
  int get effectiveTotpDigits => totpDigits ?? 6;
  int get effectiveTotpPeriod => totpPeriod ?? 30;
  String get effectiveTotpAlgorithm => totpAlgorithm ?? 'sha1';

  AccountCredential copyWith({
    String? id,
    CredentialKind? kind,
    String? label,
    String? secret,
    bool? isPrimary,
    DateTime? archivedAt,
    bool clearArchivedAt = false,
    String? note,
    int? totpDigits,
    int? totpPeriod,
    String? totpAlgorithm,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => AccountCredential(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    label: label ?? this.label,
    secret: secret ?? this.secret,
    isPrimary: isPrimary ?? this.isPrimary,
    archivedAt: clearArchivedAt ? null : (archivedAt ?? this.archivedAt),
    note: note ?? this.note,
    totpDigits: totpDigits ?? this.totpDigits,
    totpPeriod: totpPeriod ?? this.totpPeriod,
    totpAlgorithm: totpAlgorithm ?? this.totpAlgorithm,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  factory AccountCredential.fromJson(Map<String, dynamic> json) =>
      AccountCredential(
        id: json['id'] as String? ?? '',
        kind: CredentialKind.values.firstWhere(
          (e) => e.name == json['kind'],
          orElse: () => CredentialKind.custom,
        ),
        label: json['label'] as String? ?? '',
        secret: json['secret'] as String? ?? '',
        isPrimary: json['isPrimary'] as bool? ?? false,
        archivedAt: json['archivedAt'] != null
            ? DateTime.tryParse(json['archivedAt'] as String)
            : null,
        note: json['note'] as String?,
        totpDigits: json['totpDigits'] as int?,
        totpPeriod: json['totpPeriod'] as int?,
        totpAlgorithm: json['totpAlgorithm'] as String?,
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'label': label,
    'secret': secret,
    'isPrimary': isPrimary,
    'archivedAt': archivedAt?.toIso8601String(),
    'note': note,
    'totpDigits': totpDigits,
    'totpPeriod': totpPeriod,
    'totpAlgorithm': totpAlgorithm,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AccountCredential &&
          other.id == id &&
          other.kind == kind &&
          other.label == label &&
          other.secret == secret &&
          other.isPrimary == isPrimary &&
          other.archivedAt == archivedAt &&
          other.note == note &&
          other.totpDigits == totpDigits &&
          other.totpPeriod == totpPeriod &&
          other.totpAlgorithm == totpAlgorithm &&
          other.createdAt == createdAt &&
          other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    label,
    secret,
    isPrimary,
    archivedAt,
    note,
    totpDigits,
    totpPeriod,
    totpAlgorithm,
    createdAt,
    updatedAt,
  );
}
```

在 `VaultBaseData` 之后加入两个私有辅助函数：

```dart
List<AccountCredential> _parseCredentialList(Object? raw) {
  if (raw is List) {
    return raw
        .whereType<Map>()
        .map((e) => AccountCredential.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }
  if (raw is String && raw.isNotEmpty) {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded
          .whereType<Map>()
          .map((e) => AccountCredential.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
  }
  return const [];
}

List<AccountCredential> _liftLegacyCredentials(
  VaultBaseData b,
  Map<String, dynamic> json,
) {
  final result = <AccountCredential>[];
  final legacyPassword = json['password'] as String?;
  if (legacyPassword != null && legacyPassword.isNotEmpty) {
    result.add(
      AccountCredential(
        id: '${b.id}-legacy-password',
        kind: CredentialKind.password,
        label: '当前密码',
        secret: legacyPassword,
        isPrimary: true,
        createdAt: b.createdAt,
        updatedAt: b.updatedAt,
      ),
    );
  }
  final legacyTotp = json['totpSecret'] as String?;
  if (legacyTotp != null && legacyTotp.isNotEmpty) {
    result.add(
      AccountCredential(
        id: '${b.id}-legacy-totp',
        kind: CredentialKind.totp,
        label: '主验证器',
        secret: legacyTotp,
        isPrimary: true,
        totpDigits: 6,
        totpPeriod: 30,
        totpAlgorithm: 'sha1',
        createdAt: b.createdAt,
        updatedAt: b.updatedAt,
      ),
    );
  }
  return result;
}

bool _sameCredentials(
  List<AccountCredential> a,
  List<AccountCredential> b,
) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
```

- [ ] **Step 4: 给 `LoginEntry` 增加 `credentials`（保留旧字段）**

在 `LoginEntry` 类中做以下替换：

1. 字段区增加：

```dart
  final List<AccountCredential> credentials;
```

2. `.base` 构造增加参数并在初始化列表传入：

```dart
  LoginEntry.base(
    super.b, {
    this.username,
    this.email,
    this.password,
    this.url,
    this.totpSecret,
    this.notes,
    this.credentials = const [],
  }) : super.base();
```

3. 常量构造增加 `super` 外的 `credentials` 参数：

```dart
  const LoginEntry({
    required super.id,
    required super.title,
    required super.createdAt,
    required super.updatedAt,
    super.type = EntryType.login,
    super.customFields = const [],
    super.tags = const [],
    super.isFavorite = false,
    super.folderId,
    super.deletedAt,
    this.username,
    this.email,
    this.password,
    this.url,
    this.totpSecret,
    this.notes,
    this.credentials = const [],
  });
```

4. `fromJson` 改为：

```dart
  factory LoginEntry.fromJson(Map<String, dynamic> json) {
    final b = VaultBaseData.fromJson(json);
    final parsed = _parseCredentialList(json['credentials']);
    final credentials = parsed.isEmpty
        ? _liftLegacyCredentials(b, json)
        : parsed;
    return LoginEntry.base(
      b,
      username: json['username'] as String?,
      email: json['email'] as String?,
      password: json['password'] as String?,
      url: json['url'] as String?,
      totpSecret: json['totpSecret'] as String?,
      notes: json['notes'] as String?,
      credentials: credentials,
    );
  }
```

5. `copyWith` 增加 `List<AccountCredential>? credentials` 参数，并在返回的 `LoginEntry` 里传入 `credentials: credentials ?? this.credentials`。

6. `toJson` 增加：

```dart
    'credentials': credentials.map((e) => e.toJson()).toList(),
```

7. `_fieldsEqual` 增加 `&& _sameCredentials(other.credentials, credentials)`；`hashCode` 增加 `Object.hashAll(credentials)` 到 `Object.hash(...)` 参数列表。

- [ ] **Step 5: 加密策略支持附庸**

修改 `packages/vaultly_core/lib/src/vault/encryption/login_encryption_strategy.dart`：

```dart
import 'dart:convert';

import '../vault_entry.dart';
import 'field_based_encryption_strategy.dart';

/// 登录账号加密策略
///
/// 加密字段：password（仅旧数据读取）、totpSecret（仅旧数据读取）、
/// credentials（账号附庸整段 JSON）、notes、username、email
class LoginEncryptionStrategy extends FieldBasedEncryptionStrategy {
  const LoginEncryptionStrategy();

  @override
  Map<String, String> get encryptedFieldMap => const {
    'password': 'passwordEncrypted',
    'totpSecret': 'totpSecretEncrypted',
    'credentials': 'credentialsEncrypted',
    'notes': 'notesEncrypted',
    'username': 'usernameEncrypted',
    'email': 'emailEncrypted',
  };

  @override
  String? getFieldValue(VaultEntry entry, String fieldName) {
    final loginEntry = entry as LoginEntry;
    return switch (fieldName) {
      'password' => loginEntry.password,
      'totpSecret' => loginEntry.totpSecret,
      'credentials' => loginEntry.credentials.isEmpty
          ? null
          : jsonEncode(
              loginEntry.credentials.map((e) => e.toJson()).toList(),
            ),
      'notes' => loginEntry.notes,
      'username' => loginEntry.username,
      'email' => loginEntry.email,
      _ => null,
    };
  }
}
```

- [ ] **Step 6: 运行测试并修复编译问题**

Run: `cd packages/vaultly_core && dart test`
Expected: PASS（新增 6 条；既有测试全部通过）

- [ ] **Step 7: 提交**

```bash
git add packages/vaultly_core/lib/src/vault/vault_entry.dart packages/vaultly_core/lib/src/vault/encryption/login_encryption_strategy.dart packages/vaultly_core/test/account_credential_test.dart
git commit -m "feat(core): add AccountCredential and embedded credentials to LoginEntry"
```

---

### Task 2: 主附庸辅助、归一化与搜索标签

**Files:**
- Modify: `packages/vaultly_core/lib/src/vault/vault_entry.dart`
- Modify: `packages/vaultly_core/lib/src/vault/search/entry_search_strategy.dart`
- Test: `packages/vaultly_core/test/login_credential_helpers_test.dart`（新建）

- [ ] **Step 1: 写失败测试**

创建 `packages/vaultly_core/test/login_credential_helpers_test.dart`：

```dart
import 'package:test/test.dart';
import 'package:vaultly_core/vaultly_core.dart';

void main() {
  final t0 = DateTime(2026, 1, 1, 12);

  AccountCredential cred(
    String id,
    CredentialKind kind, {
    String label = 'l',
    String secret = 's',
    bool isPrimary = false,
    DateTime? archivedAt,
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: label,
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    createdAt: t0,
    updatedAt: t0,
  );

  LoginEntry login(List<AccountCredential> credentials) => LoginEntry(
    id: 'acc',
    title: 'Demo',
    createdAt: t0,
    updatedAt: t0,
    credentials: credentials,
  );

  test('primaryPassword / activePasswords / archivedPasswords 正确分类', () {
    final entry = login([
      cred('p-old', CredentialKind.password, isPrimary: false, archivedAt: t0),
      cred('p1', CredentialKind.password, label: '当前密码', isPrimary: true),
      cred('p2', CredentialKind.password, label: '备用密码'),
    ]);

    expect(entry.primaryPassword?.id, 'p1');
    expect(entry.activePasswords.map((c) => c.id), ['p1', 'p2']);
    expect(entry.archivedPasswords.map((c) => c.id), ['p-old']);
  });

  test('primaryTotp 无主时回退第一条 TOTP', () {
    final entry = login([
      cred('t1', CredentialKind.totp, label: '主验证器'),
      cred('t2', CredentialKind.totp, label: '备用验证器'),
    ]);
    expect(entry.primaryTotp?.id, 't1');
  });

  test('rotatePrimaryPassword 归档旧主密码并设置新主密码', () {
    final entry = login([
      cred('p1', CredentialKind.password, secret: 'old', isPrimary: true),
      cred('t1', CredentialKind.totp, isPrimary: true),
    ]);

    final rotated = entry.rotatePrimaryPassword(
      cred('p2', CredentialKind.password, secret: 'new', isPrimary: true),
      at: t0.add(const Duration(days: 1)),
    );

    final oldPw = rotated.credentials.firstWhere((c) => c.id == 'p1');
    final newPw = rotated.credentials.firstWhere((c) => c.id == 'p2');
    expect(oldPw.isPrimary, isFalse);
    expect(oldPw.archivedAt, isNotNull);
    expect(newPw.isPrimary, isTrue);
    expect(rotated.primaryPassword?.secret, 'new');
  });

  test('normalizeCredentialPrimaries 保证同 kind 仅一个主附庸', () {
    final credentials = [
      cred('p1', CredentialKind.password, isPrimary: true),
      cred('p2', CredentialKind.password, isPrimary: true),
      cred('t1', CredentialKind.totp, isPrimary: true),
      cred('t2', CredentialKind.totp, isPrimary: true),
      cred('r1', CredentialKind.recoveryCodes, isPrimary: true),
    ];

    normalizeCredentialPrimaries(credentials);

    expect(
      credentials.where((c) => c.kind == CredentialKind.password && c.isPrimary).map((c) => c.id),
      ['p1'],
    );
    expect(
      credentials.where((c) => c.kind == CredentialKind.totp && c.isPrimary).map((c) => c.id),
      ['t1'],
    );
    expect(
      credentials.where((c) => c.kind == CredentialKind.recoveryCodes && c.isPrimary),
      isEmpty,
    );
  });

  test('搜索匹配附庸 label，不匹配 secret', () {
    final entry = login([
      cred(
        't1',
        CredentialKind.totp,
        label: '备用验证器',
        secret: 'JBSWY3DPEHPK3PXP',
        isPrimary: true,
      ),
    ]);
    final strategy = const LoginEntrySearchStrategy();

    expect(strategy.matches(entry, '备用'), isTrue);
    expect(strategy.matches(entry, 'jbsWY3'.toLowerCase()), isFalse);
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `cd packages/vaultly_core && dart test test/login_credential_helpers_test.dart`
Expected: FAIL（扩展/函数不存在）

- [ ] **Step 3: 实现扩展与归一化**

在 `vault_entry.dart` 的 `LoginEntry` 类之后追加：

```dart
extension LoginEntryCredentials on LoginEntry {
  /// 活跃（未归档）密码，主密码排第一。
  List<AccountCredential> get activePasswords {
    final active = credentials
        .where((c) => c.kind == CredentialKind.password && !c.isArchived)
        .toList();
    final primary = active.where((c) => c.isPrimary).toList();
    if (primary.isEmpty) return active;
    return [
      primary.first,
      ...active.where((c) => c.id != primary.first.id),
    ];
  }

  AccountCredential? get primaryPassword {
    final active = credentials
        .where((c) => c.kind == CredentialKind.password && !c.isArchived)
        .toList();
    if (active.isEmpty) return null;
    return active.firstWhere((c) => c.isPrimary, orElse: () => active.first);
  }

  List<AccountCredential> get archivedPasswords => credentials
      .where((c) => c.kind == CredentialKind.password && c.isArchived)
      .toList();

  List<AccountCredential> get totpCredentials =>
      credentials.where((c) => c.kind == CredentialKind.totp).toList();

  AccountCredential? get primaryTotp {
    final totps = totpCredentials;
    if (totps.isEmpty) return null;
    return totps.firstWhere((c) => c.isPrimary, orElse: () => totps.first);
  }

  /// 更换主密码：旧主密码归档，新密码成为唯一主密码。
  LoginEntry rotatePrimaryPassword(
    AccountCredential newPassword, {
    DateTime? at,
  }) {
    if (newPassword.kind != CredentialKind.password) {
      throw ArgumentError.value(
        newPassword.kind,
        'newPassword.kind',
        '必须是密码附庸',
      );
    }
    final now = at ?? DateTime.now();
    final next = <AccountCredential>[
      for (final c in credentials)
        if (c.kind == CredentialKind.password && c.isPrimary && !c.isArchived)
          c.copyWith(isPrimary: false, archivedAt: now, updatedAt: now)
        else if (c.kind == CredentialKind.password && c.isPrimary)
          c.copyWith(isPrimary: false, updatedAt: now)
        else
          c,
      newPassword.copyWith(
        isPrimary: true,
        clearArchivedAt: true,
        updatedAt: now,
      ),
    ];
    return copyWith(credentials: next, updatedAt: now);
  }
}

/// 归一化主附庸标记（原地替换列表中的不可变元素）。
///
/// - 密码 / TOTP 各至多一个主附庸；无主时第一条活跃项自动成为主；
/// - 归档密码、恢复码、其他凭据永远不是主。
void normalizeCredentialPrimaries(List<AccountCredential> credentials) {
  for (var i = 0; i < credentials.length; i++) {
    final c = credentials[i];
    if (c.kind != CredentialKind.password &&
        c.kind != CredentialKind.totp) {
      if (c.isPrimary) {
        credentials[i] = c.copyWith(isPrimary: false);
      }
      continue;
    }
    if (c.isArchived && c.isPrimary) {
      credentials[i] = c.copyWith(isPrimary: false);
    }
  }
  for (final kind in [CredentialKind.password, CredentialKind.totp]) {
    final active = credentials
        .where((c) => c.kind == kind && !c.isArchived)
        .toList();
    if (active.isEmpty) continue;
    final primary = active.where((c) => c.isPrimary).toList();
    final keepId = primary.isNotEmpty ? primary.first.id : active.first.id;
    for (var i = 0; i < credentials.length; i++) {
      final c = credentials[i];
      if (c.kind == kind && !c.isArchived) {
        final shouldBePrimary = c.id == keepId;
        if (c.isPrimary != shouldBePrimary) {
          credentials[i] = c.copyWith(isPrimary: shouldBePrimary);
        }
      }
    }
  }
}
```

- [ ] **Step 4: 搜索策略加入附庸 label**

修改 `entry_search_strategy.dart` 的 `LoginEntrySearchStrategy.matches`：

```dart
  @override
  bool matches(VaultEntry entry, String query) {
    final loginEntry = entry as LoginEntry;
    return [
      loginEntry.username,
      loginEntry.email,
      loginEntry.url,
      loginEntry.notes,
      ...loginEntry.credentials.map((c) => c.label),
    ].any((field) => field?.toLowerCase().contains(query) ?? false);
  }
```

- [ ] **Step 5: 运行核心测试**

Run: `cd packages/vaultly_core && dart test`
Expected: PASS

- [ ] **Step 6: 提交**

```bash
git add packages/vaultly_core/lib/src/vault/vault_entry.dart packages/vaultly_core/lib/src/vault/search/entry_search_strategy.dart packages/vaultly_core/test/login_credential_helpers_test.dart
git commit -m "feat(core): add credential helpers, primary normalization and label search"
```

---

### Task 3: 账号表单层（CredentialDraft + 控制器 + 添加页）

**Files:**
- Create: `lib/features/vault/presentation/widgets/entry_forms/credential_draft.dart`
- Modify: `lib/features/vault/presentation/widgets/entry_forms/entry_form_controllers.dart`
- Modify: `lib/features/vault/presentation/widgets/entry_forms/login_form_section.dart`
- Modify: `lib/features/vault/presentation/add_entry_page.dart`
- Test: `test/account_form_logic_test.dart`（新建）

- [ ] **Step 1: 写失败测试**

创建 `test/account_form_logic_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/vault/presentation/widgets/entry_forms/credential_draft.dart';
import 'package:vaultly/features/vault/presentation/widgets/entry_forms/entry_form_controllers.dart';
import 'package:vaultly_core/vaultly_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime(2026, 1, 1, 12);

  AccountCredential cred(
    String id,
    CredentialKind kind, {
    String label = '',
    String secret = '',
    bool isPrimary = false,
    DateTime? archivedAt,
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: label,
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    createdAt: t0,
    updatedAt: t0,
  );

  test('loadFrom 把主密码放进 password 控制器，其余附庸进 drafts', () {
    final c = EntryFormControllers();
    addTearDown(c.dispose);
    final entry = LoginEntry(
      id: 'a',
      title: 'Demo',
      createdAt: t0,
      updatedAt: t0,
      username: 'alice',
      credentials: [
        cred('p1', CredentialKind.password, label: '当前密码', secret: 'pw', isPrimary: true),
        cred('h1', CredentialKind.password, label: '旧密码', secret: 'old', archivedAt: t0),
        cred('t1', CredentialKind.totp, label: '主验证器', secret: 'JBSW', isPrimary: true),
      ],
    );

    c.loadFrom(entry);

    expect(c.username.text, 'alice');
    expect(c.password.text, 'pw');
    expect(c.credentials.map((d) => d.id), ['h1', 't1']);
  });

  test('mergeLoginCredentials 修改主密码时归档旧密码并保留 TOTP', () {
    final original = LoginEntry(
      id: 'a',
      title: 'Demo',
      createdAt: t0,
      updatedAt: t0,
      credentials: [
        cred('p1', CredentialKind.password, label: '当前密码', secret: 'old', isPrimary: true),
        cred('t1', CredentialKind.totp, label: '主验证器', secret: 'JBSW', isPrimary: true),
      ],
    );
    final totp = CredentialDraft.fromCredential(original.credentials[1]);

    final merged = mergeLoginCredentials(
      original: original,
      currentPassword: 'new',
      drafts: [totp],
      now: t0.add(const Duration(days: 1)),
      idGenerator: () => 'p2',
    );

    final old = merged.firstWhere((c) => c.id == 'p1');
    final fresh = merged.firstWhere((c) => c.id == 'p2');
    expect(old.archivedAt, isNotNull);
    expect(old.isPrimary, isFalse);
    expect(fresh.secret, 'new');
    expect(fresh.isPrimary, isTrue);
    expect(merged.any((c) => c.kind == CredentialKind.totp && c.isPrimary), isTrue);
    totp.dispose();
  });

  test('mergeLoginCredentials 密码未变时复用原附庸 id', () {
    final original = LoginEntry(
      id: 'a',
      title: 'Demo',
      createdAt: t0,
      updatedAt: t0,
      credentials: [
        cred('p1', CredentialKind.password, label: '当前密码', secret: 'same', isPrimary: true),
      ],
    );

    final merged = mergeLoginCredentials(
      original: original,
      currentPassword: 'same',
      drafts: const [],
      now: t0.add(const Duration(hours: 1)),
      idGenerator: () => 'should-not-be-used',
    );

    expect(merged.single.id, 'p1');
    expect(merged.single.secret, 'same');
  });

  test('多 TOTP 草稿保存后只有第一条是主验证器', () {
    final t1 = CredentialDraft(kind: CredentialKind.totp, label: 'A', secret: 'S1', isPrimary: true);
    final t2 = CredentialDraft(kind: CredentialKind.totp, label: 'B', secret: 'S2', isPrimary: true);
    addTearDown(() {
      t1.dispose();
      t2.dispose();
    });

    final merged = mergeLoginCredentials(
      original: null,
      currentPassword: '',
      drafts: [t1, t2],
      now: t0,
      idGenerator: () => 'unused',
    );

    expect(merged.where((c) => c.kind == CredentialKind.totp && c.isPrimary).length, 1);
    expect(merged.firstWhere((c) => c.kind == CredentialKind.totp && c.isPrimary).label, 'A');
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `flutter test test/account_form_logic_test.dart`
Expected: FAIL（`credential_draft.dart` 不存在）

- [ ] **Step 3: 新建 `credential_draft.dart`**

```dart
import 'package:flutter/material.dart';
import 'package:vaultly_core/vaultly_core.dart';

/// 表单态的附庸草稿：持有编辑控制器，保存时转成不可变 [AccountCredential]。
class CredentialDraft {
  static int _seq = 0;

  CredentialDraft({
    String? id,
    required this.kind,
    required String label,
    String secret = '',
    String note = '',
    this.isPrimary = false,
    this.archivedAt,
    this.totpDigits,
    this.totpPeriod,
    this.totpAlgorithm,
    this.createdAt,
  }) : id = id ?? '${DateTime.now().microsecondsSinceEpoch}-${_seq++}',
       labelController = TextEditingController(text: label),
       secretController = TextEditingController(text: secret),
       noteController = TextEditingController(text: note);

  final String id;
  final CredentialKind kind;
  final TextEditingController labelController;
  final TextEditingController secretController;
  final TextEditingController noteController;
  bool isPrimary;
  final DateTime? archivedAt;
  final int? totpDigits;
  final int? totpPeriod;
  final String? totpAlgorithm;
  final DateTime? createdAt;

  factory CredentialDraft.fromCredential(AccountCredential c) =>
      CredentialDraft(
        id: c.id,
        kind: c.kind,
        label: c.label,
        secret: c.secret,
        note: c.note ?? '',
        isPrimary: c.isPrimary,
        archivedAt: c.archivedAt,
        totpDigits: c.totpDigits,
        totpPeriod: c.totpPeriod,
        totpAlgorithm: c.totpAlgorithm,
        createdAt: c.createdAt,
      );

  AccountCredential toCredential({required DateTime now}) {
    final label = labelController.text.trim();
    final note = noteController.text.trim();
    return AccountCredential(
      id: id,
      kind: kind,
      label: label.isEmpty ? defaultCredentialLabel(kind) : label,
      secret: secretController.text,
      isPrimary: isPrimary,
      archivedAt: archivedAt,
      note: note.isEmpty ? null : note,
      totpDigits: totpDigits,
      totpPeriod: totpPeriod,
      totpAlgorithm: totpAlgorithm,
      createdAt: createdAt ?? now,
      updatedAt: now,
    );
  }

  void dispose() {
    labelController.dispose();
    secretController.dispose();
    noteController.dispose();
  }
}

String defaultCredentialLabel(CredentialKind kind) => switch (kind) {
  CredentialKind.password => '当前密码',
  CredentialKind.totp => '验证器',
  CredentialKind.recoveryCodes => '恢复码',
  CredentialKind.apiKey => 'API Key',
  CredentialKind.securityQuestion => '安全问题',
  CredentialKind.custom => '其他凭据',
};

/// 把保存表单（当前主密码 + 附庸草稿）合并成账号的 `credentials` 列表。
///
/// 规则：
/// - 当前主密码非空：未变化复用原附庸 id，变化则旧主密码归档、新密码成为主；
/// - 当前主密码被清空：原主密码归档进历史；
/// - 草稿里的空 secret 条目不落库；
/// - 最后统一归一化主附庸标记。
List<AccountCredential> mergeLoginCredentials({
  required LoginEntry? original,
  required String currentPassword,
  required List<CredentialDraft> drafts,
  required DateTime now,
  required String Function() idGenerator,
}) {
  final result = <AccountCredential>[];
  final originalPrimary = original?.primaryPassword;

  if (currentPassword.isNotEmpty) {
    final unchanged =
        originalPrimary != null && originalPrimary.secret == currentPassword;
    if (unchanged) {
      result.add(
        originalPrimary.copyWith(
          isPrimary: true,
          clearArchivedAt: true,
          updatedAt: now,
        ),
      );
    } else {
      if (originalPrimary != null) {
        result.add(
          originalPrimary.copyWith(
            isPrimary: false,
            archivedAt: now,
            updatedAt: now,
          ),
        );
      }
      result.add(
        AccountCredential(
          id: idGenerator(),
          kind: CredentialKind.password,
          label: originalPrimary?.label ?? '当前密码',
          secret: currentPassword,
          isPrimary: true,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
  } else if (originalPrimary != null) {
    result.add(
      originalPrimary.copyWith(
        isPrimary: false,
        archivedAt: now,
        updatedAt: now,
      ),
    );
  }

  for (final draft in drafts) {
    if (draft.secretController.text.isEmpty) continue;
    result.add(draft.toCredential(now: now));
  }

  normalizeCredentialPrimaries(result);
  return result;
}
```

- [ ] **Step 4: 更新 `entry_form_controllers.dart`**

替换文件内容为：

```dart
import 'package:flutter/material.dart';
import 'package:vaultly_core/vaultly_core.dart';

import 'credential_draft.dart';

/// 银行卡表单局部状态（有效期与卡类型）。
class BankCardFormState {
  int? expiryMonth;
  int? expiryYear;
  CardType cardType;

  BankCardFormState({
    this.expiryMonth,
    this.expiryYear,
    this.cardType = CardType.other,
  });

  factory BankCardFormState.of(BankCardEntry? entry) => BankCardFormState(
    expiryMonth: entry?.expiryMonth,
    expiryYear: entry?.expiryYear,
    cardType: entry?.cardType ?? CardType.other,
  );
}

/// 身份表单局部状态（出生日期）。
class IdentityFormState {
  DateTime? birthDate;

  IdentityFormState({this.birthDate});

  factory IdentityFormState.of(IdentityEntry? entry) =>
      IdentityFormState(birthDate: entry?.birthDate);
}

/// 添加/编辑条目页的表单控制器集合。
///
/// 登录类条目：`password` 是当前主密码，`credentials` 是其他附庸草稿
/// （含历史密码、TOTP、恢复码、其他凭据）。
class EntryFormControllers {
  // 通用
  final title = TextEditingController();
  final tags = TextEditingController();

  // 登录账号
  final username = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  final url = TextEditingController();
  final notes = TextEditingController();
  final List<CredentialDraft> credentials = [];

  // 银行卡
  final cardNumber = TextEditingController();
  final cardHolder = TextEditingController();
  final cvv = TextEditingController();
  final bankName = TextEditingController();

  // 安全笔记
  final noteContent = TextEditingController();

  // 身份
  final firstName = TextEditingController();
  final lastName = TextEditingController();
  final middleName = TextEditingController();
  final idNumber = TextEditingController();
  final phone = TextEditingController();
  final address = TextEditingController();

  /// 从已有条目回填全部字段。
  void loadFrom(VaultEntry entry) {
    title.text = entry.title;
    tags.text = entry.tags.join(', ');

    if (entry is LoginEntry) {
      username.text = entry.username ?? '';
      email.text = entry.email ?? '';
      url.text = entry.url ?? '';
      notes.text = entry.notes ?? '';
      final primary = entry.primaryPassword;
      password.text = primary?.secret ?? '';
      for (final draft in credentials) {
        draft.dispose();
      }
      credentials
        ..clear()
        ..addAll(
          entry.credentials
              .where((c) => c.id != primary?.id)
              .map(CredentialDraft.fromCredential),
        );
    } else if (entry is BankCardEntry) {
      cardNumber.text = entry.cardNumber ?? '';
      cardHolder.text = entry.cardHolderName ?? '';
      cvv.text = entry.cvv ?? '';
      bankName.text = entry.bankName ?? '';
    } else if (entry is SecureNoteEntry) {
      noteContent.text = entry.content ?? '';
    } else if (entry is IdentityEntry) {
      firstName.text = entry.firstName ?? '';
      lastName.text = entry.lastName ?? '';
      middleName.text = entry.middleName ?? '';
      idNumber.text = entry.idNumber ?? '';
      phone.text = entry.phone ?? '';
      email.text = entry.email ?? '';
      address.text = entry.address ?? '';
    }
  }

  void dispose() {
    for (final c in [
      title,
      tags,
      username,
      email,
      password,
      url,
      notes,
      cardNumber,
      cardHolder,
      cvv,
      bankName,
      noteContent,
      firstName,
      lastName,
      middleName,
      idNumber,
      phone,
      address,
    ]) {
      c.dispose();
    }
    for (final draft in credentials) {
      draft.dispose();
    }
  }
}
```

- [ ] **Step 5: 重写 `login_form_section.dart`**

替换为以下内容：

```dart
import 'package:flutter/material.dart';
import 'package:vaultly_core/vaultly_core.dart';

import '../../../../../shared/widgets/secure_text_field.dart';
import '../../../../../ui/theme/tokens.dart';
import '../../../../../ui/theme/vaultly_colors.dart';
import '../../../../tools/presentation/password_generator_dialog.dart';
import '../../../../tools/presentation/password_strength_indicator.dart';
import 'credential_draft.dart';
import 'entry_form_controllers.dart';

/// 账号表单分区：账号字段 / 当前密码 / 历史密码 / 2FA / 恢复码 / 其他凭据。
class LoginFormSection extends StatelessWidget {
  final EntryFormControllers controllers;
  final int passwordStrength;
  final VoidCallback onPasswordChanged;
  final Future<void> Function()? onScanTotp;

  /// 列表项增删后通知宿主页 setState。
  final VoidCallback onChanged;

  const LoginFormSection({
    super.key,
    required this.controllers,
    required this.passwordStrength,
    required this.onPasswordChanged,
    required this.onChanged,
    this.onScanTotp,
  });

  Future<void> _showPasswordGenerator(BuildContext context) async {
    final password = await showDialog<String>(
      context: context,
      builder: (context) => PasswordGeneratorDialog(
        initialPassword: controllers.password.text.isNotEmpty
            ? controllers.password.text
            : null,
      ),
    );
    if (password != null) {
      controllers.password.text = password;
      onPasswordChanged();
    }
  }

  void _addTotp() {
    final hasTotp = controllers.credentials.any(
      (d) => d.kind == CredentialKind.totp,
    );
    controllers.credentials.add(
      CredentialDraft(
        kind: CredentialKind.totp,
        label: hasTotp ? '备用验证器' : '主验证器',
        isPrimary: !hasTotp,
      ),
    );
    onChanged();
  }

  void _addRecoveryCodes() {
    controllers.credentials.add(
      CredentialDraft(kind: CredentialKind.recoveryCodes, label: '恢复码'),
    );
    onChanged();
  }

  void _addOther(CredentialKind kind) {
    controllers.credentials.add(
      CredentialDraft(kind: kind, label: defaultCredentialLabel(kind)),
    );
    onChanged();
  }

  void _remove(CredentialDraft draft) {
    controllers.credentials.remove(draft);
    final totps = controllers.credentials
        .where((d) => d.kind == CredentialKind.totp && d.archivedAt == null)
        .toList();
    for (var i = 0; i < totps.length; i++) {
      totps[i].isPrimary = i == 0;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => draft.dispose());
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final history = controllers.credentials
        .where(
          (d) => d.kind == CredentialKind.password && d.archivedAt != null,
        )
        .toList();
    final totps = controllers.credentials
        .where((d) => d.kind == CredentialKind.totp)
        .toList();
    final recovery = controllers.credentials
        .where((d) => d.kind == CredentialKind.recoveryCodes)
        .toList();
    final others = controllers.credentials
        .where(
          (d) =>
              d.kind == CredentialKind.apiKey ||
              d.kind == CredentialKind.securityQuestion ||
              d.kind == CredentialKind.custom,
        )
        .toList();
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: controllers.username,
          decoration: const InputDecoration(
            labelText: '用户名',
            hintText: '用户名或账号',
            prefixIcon: Icon(Icons.person),
          ),
        ),
        const SizedBox(height: AppTokens.spaceL),
        TextFormField(
          controller: controllers.email,
          decoration: const InputDecoration(
            labelText: '邮箱',
            prefixIcon: Icon(Icons.email),
          ),
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: AppTokens.spaceL),
        TextFormField(
          controller: controllers.url,
          decoration: const InputDecoration(
            labelText: '网站 URL',
            hintText: 'https://example.com',
            prefixIcon: Icon(Icons.link),
          ),
          keyboardType: TextInputType.url,
        ),
        const SizedBox(height: AppTokens.spaceL),
        _label(context, '密码'),
        SecureTextField(
          controller: controllers.password,
          labelText: '当前密码',
          prefixIcon: Icons.lock,
          onChanged: (_) => onPasswordChanged(),
          suffixIcon: IconButton(
            icon: const Icon(Icons.auto_awesome),
            onPressed: () => _showPasswordGenerator(context),
            tooltip: '生成密码',
          ),
        ),
        const SizedBox(height: AppTokens.spaceS),
        PasswordStrengthIndicator(strength: passwordStrength),
        if (history.isNotEmpty) ...[
          const SizedBox(height: AppTokens.spaceM),
          Text(
            '历史密码（${history.length}）',
            style: TextStyle(fontSize: 12, color: colorScheme.textMuted),
          ),
          for (final draft in history)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                draft.labelController.text.isEmpty
                    ? '历史密码'
                    : draft.labelController.text,
              ),
              subtitle: Text(
                draft.archivedAt == null
                    ? ''
                    : '归档于 ${draft.archivedAt!.year}-'
                          '${draft.archivedAt!.month.toString().padLeft(2, '0')}-'
                          '${draft.archivedAt!.day.toString().padLeft(2, '0')}',
              ),
              trailing: IconButton(
                icon: Icon(Icons.delete_outline_rounded, color: colorScheme.error),
                onPressed: () => _remove(draft),
                tooltip: '删除历史密码',
              ),
            ),
        ],
        const SizedBox(height: AppTokens.spaceL),
        _label(context, '两步验证（2FA）'),
        for (final draft in totps)
          _DraftCard(
            draft: draft,
            secretLabel: 'TOTP 密钥',
            secretMaxLines: 1,
            onRemove: () => _remove(draft),
          ),
        Row(
          children: [
            if (onScanTotp != null)
              TextButton.icon(
                onPressed: onScanTotp,
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: const Text('扫码添加'),
              ),
            TextButton.icon(
              onPressed: _addTotp,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('手动添加 2FA'),
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceL),
        _label(context, '恢复码 / 备用码'),
        for (final draft in recovery)
          _DraftCard(
            draft: draft,
            secretLabel: '恢复码（每行一个）',
            secretMaxLines: 4,
            onRemove: () => _remove(draft),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _addRecoveryCodes,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('添加恢复码'),
          ),
        ),
        const SizedBox(height: AppTokens.spaceL),
        _label(context, '其他凭据'),
        for (final draft in others)
          _DraftCard(
            draft: draft,
            secretLabel: '凭据值',
            secretMaxLines: 1,
            showNote: true,
            onRemove: () => _remove(draft),
          ),
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: () => _addOther(CredentialKind.apiKey),
              icon: const Icon(Icons.vpn_key_outlined, size: 16),
              label: const Text('API Key'),
            ),
            TextButton.icon(
              onPressed: () => _addOther(CredentialKind.securityQuestion),
              icon: const Icon(Icons.help_outline_rounded, size: 16),
              label: const Text('安全问题'),
            ),
            TextButton.icon(
              onPressed: () => _addOther(CredentialKind.custom),
              icon: const Icon(Icons.more_horiz_rounded, size: 16),
              label: const Text('自定义'),
            ),
          ],
        ),
        const SizedBox(height: AppTokens.spaceL),
        TextFormField(
          controller: controllers.notes,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: '备注',
            prefixIcon: Icon(Icons.note),
          ),
        ),
      ],
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: AppTokens.spaceS),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: Theme.of(context).colorScheme.textMuted,
      ),
    ),
  );
}

class _DraftCard extends StatelessWidget {
  final CredentialDraft draft;
  final String secretLabel;
  final int secretMaxLines;
  final bool showNote;
  final VoidCallback onRemove;

  const _DraftCard({
    required this.draft,
    required this.secretLabel,
    required this.secretMaxLines,
    required this.onRemove,
    this.showNote = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: AppTokens.spaceM),
      padding: const EdgeInsets.all(AppTokens.spaceM),
      decoration: BoxDecoration(
        color: colorScheme.surfaceAlt,
        borderRadius: BorderRadius.circular(AppTokens.radiusM),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: draft.labelController,
                  decoration: const InputDecoration(labelText: '显示名'),
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, color: colorScheme.textMuted),
                onPressed: onRemove,
                tooltip: '移除',
              ),
            ],
          ),
          const SizedBox(height: AppTokens.spaceS),
          TextFormField(
            controller: draft.secretController,
            maxLines: secretMaxLines,
            decoration: InputDecoration(labelText: secretLabel),
          ),
          if (showNote) ...[
            const SizedBox(height: AppTokens.spaceS),
            TextFormField(
              controller: draft.noteController,
              decoration: const InputDecoration(labelText: '备注'),
            ),
          ],
        ],
      ),
    );
  }
}
```

- [ ] **Step 6: 更新 `add_entry_page.dart`**

改动点：

1. 增加 import：

```dart
import 'widgets/entry_forms/credential_draft.dart';
```

2. 在 `_AddEntryPageState` 增加：

```dart
  int _credentialSeq = 0;
```

3. `_applyScannedTotp` 与 `_scanTotpQrCode` 替换为：

```dart
  void _applyScannedTotp(TOTPConfig config) {
    final hasTotp = _c.credentials.any(
      (d) => d.kind == CredentialKind.totp,
    );
    final label = config.issuer.isNotEmpty
        ? config.issuer
        : (config.accountName.isNotEmpty ? config.accountName : '主验证器');
    _c.credentials.add(
      CredentialDraft(
        kind: CredentialKind.totp,
        label: hasTotp ? '备用验证器' : label,
        secret: config.secret,
        isPrimary: !hasTotp,
        totpDigits: config.digits,
        totpPeriod: config.period,
        totpAlgorithm: config.algorithm.name,
      ),
    );
    if (_c.title.text.isEmpty && label.isNotEmpty) {
      _c.title.text = label;
    }
  }

  Future<void> _scanTotpQrCode() async {
    final scanned = await context.push<TOTPConfig>('/scan-totp');
    if (scanned == null || !mounted) return;

    setState(() => _applyScannedTotp(scanned));
    final label = scanned.issuer.isNotEmpty
        ? scanned.issuer
        : scanned.accountName;
    AppToast.show(context, label.isEmpty ? '已填入 TOTP 密钥' : '已识别：$label');
  }
```

4. `initState` 中 `if (widget.scannedTotp != null) _applyScannedTotp(...)` 保持不变（现在它写入 drafts）。

5. `_persistEntry` 的 `case EntryType.login:` 替换为：

```dart
      case EntryType.login:
        final originalLogin = _originalEntry is LoginEntry
            ? _originalEntry! as LoginEntry
            : null;
        final credentials = mergeLoginCredentials(
          original: originalLogin,
          currentPassword: _c.password.text,
          drafts: _c.credentials,
          now: now,
          idGenerator: () =>
              '${DateTime.now().microsecondsSinceEpoch}-${_credentialSeq++}',
        );
        AccountCredential? primaryTotp;
        for (final c in credentials) {
          if (c.kind == CredentialKind.totp && c.isPrimary) {
            primaryTotp = c;
            break;
          }
        }
        entry = LoginEntry(
          id: id,
          title: _c.title.text,
          createdAt: createdAt,
          updatedAt: now,
          tags: tags,
          username: _c.username.text.isNotEmpty ? _c.username.text : null,
          email: _c.email.text.isNotEmpty ? _c.email.text : null,
          password: _c.password.text.isNotEmpty ? _c.password.text : null,
          url: _c.url.text.isNotEmpty ? _c.url.text : null,
          notes: _c.notes.text.isNotEmpty ? _c.notes.text : null,
          totpSecret: primaryTotp?.secret,
          credentials: credentials,
        );
        break;
```

> 注：`password` / `totpSecret` 两个兼容镜像参数将在 Task 6 删除。

6. 把 `LoginFormSection` 调用处改为传 `onChanged`：

```dart
      case EntryType.login:
        return [
          LoginFormSection(
            controllers: _c,
            passwordStrength: _passwordStrength,
            onPasswordChanged: () {},
            onScanTotp: _scanTotpQrCode,
            onChanged: () => setState(() {}),
          ),
        ];
```

7. `_typeSectionTitle` 的 `EntryType.login` 分支改为 `'账号'`。

- [ ] **Step 7: 运行测试与静态分析**

Run: `flutter test test/account_form_logic_test.dart && flutter test`
Expected: PASS（若既有测试因 `EntryFormControllers` 字段变化编译失败，按错误提示修正测试中的旧引用；当前仓库测试未直接引用 `totpSecret` 控制器）

- [ ] **Step 8: 提交**

```bash
git add lib/features/vault/presentation/widgets/entry_forms/credential_draft.dart lib/features/vault/presentation/widgets/entry_forms/entry_form_controllers.dart lib/features/vault/presentation/widgets/entry_forms/login_form_section.dart lib/features/vault/presentation/add_entry_page.dart test/account_form_logic_test.dart
git commit -m "feat(app): account form supports multiple credential attachments"
```

---

### Task 4: 详情页 / 列表 / 工具页读取附庸

**Files:**
- Modify: `lib/features/tools/totp_service.dart`
- Modify: `lib/features/vault/presentation/widgets/totp_pill.dart`
- Modify: `lib/features/vault/presentation/widgets/entry_card_widget.dart`
- Modify: `lib/features/vault/presentation/entry_detail_page.dart`
- Modify: `lib/features/vault/presentation/vault_page.dart`
- Modify: `lib/features/vault/presentation/favorites_page.dart`
- Modify: `lib/features/tools/presentation/tools_page.dart`
- Modify: `lib/features/vault/presentation/widgets/entry_type_helper.dart`
- Test: `test/totp_service_test.dart`（新建）
- Test: `test/account_detail_page_test.dart`（新建）

- [ ] **Step 1: 写 TOTP 与详情页失败测试**

创建 `test/totp_service_test.dart`：

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/tools/totp_service.dart';

void main() {
  final service = TOTPService();
  const secret = 'JBSWY3DPEHPK3PXP';

  test('支持 digits=8 的生成与校验', () {
    final code = service.generateTOTP(secret, digits: 8);
    expect(code.length, 8);
    expect(service.validateTOTP(code, secret, digits: 8), isTrue);
  });

  test('algorithm 不同则校验不通过', () {
    final sha256Code = service.generateTOTP(
      secret,
      algorithm: Algorithm.sha256,
    );
    expect(service.validateTOTP(sha256Code, secret), isFalse);
    expect(
      service.validateTOTP(sha256Code, secret, algorithm: Algorithm.sha256),
      isTrue,
    );
  });

  test('totpAlgorithmFromName 映射大小写', () {
    expect(totpAlgorithmFromName('SHA256'), Algorithm.sha256);
    expect(totpAlgorithmFromName('sha512'), Algorithm.sha512);
    expect(totpAlgorithmFromName(null), Algorithm.sha1);
  });
}
```

创建 `test/account_detail_page_test.dart`：

```dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/vault/data/vault_service.dart';
import 'package:vaultly/features/vault/presentation/entry_detail_page.dart';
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

  AccountCredential cred(
    String id,
    CredentialKind kind, {
    required String label,
    required String secret,
    bool isPrimary = false,
    DateTime? archivedAt,
    int? digits,
    int? period,
    String? algorithm,
  }) => AccountCredential(
    id: id,
    kind: kind,
    label: label,
    secret: secret,
    isPrimary: isPrimary,
    archivedAt: archivedAt,
    totpDigits: digits,
    totpPeriod: period,
    totpAlgorithm: algorithm,
    createdAt: t0,
    updatedAt: t0,
  );

  LoginEntry account() => LoginEntry(
    id: 'acc-1',
    title: 'GitHub',
    createdAt: t0,
    updatedAt: t0,
    username: 'alice',
    credentials: [
      cred('p1', CredentialKind.password, label: '当前密码', secret: 'P@ss!', isPrimary: true),
      cred('t1', CredentialKind.totp, label: '主验证器', secret: 'JBSWY3DPEHPK3PXP', isPrimary: true, digits: 6, period: 30, algorithm: 'sha1'),
      cred('t2', CredentialKind.totp, label: '备用验证器', secret: 'JBSWY3DPEHPK3PXP', isPrimary: false, digits: 8, period: 60, algorithm: 'sha1'),
      cred('r1', CredentialKind.recoveryCodes, label: 'GitHub 恢复码', secret: 'AAAA-BBBB\nCCCC-DDDD'),
      cred('h1', CredentialKind.password, label: '旧密码', secret: 'OldP@ss!', archivedAt: t0),
    ],
  );

  testWidgets('详情页展示多张 TOTP 卡片，恢复码默认折叠，显示历史密码入口', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(vaultNotifierProvider.notifier);
    await notifier.unlock(testKey());
    await notifier.addEntry(account());

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const EntryDetailPage(entryId: 'acc-1'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('主验证器 · 每 30 秒刷新'), findsOneWidget);
    expect(find.text('备用验证器 · 每 60 秒刷新'), findsOneWidget);
    expect(find.textContaining('AAAA-BBBB'), findsNothing);
    expect(find.text('历史密码（1）'), findsOneWidget);

    await tester.tap(find.text('GitHub 恢复码'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('AAAA-BBBB'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
```

- [ ] **Step 2: 运行测试确认失败**

Run: `flutter test test/totp_service_test.dart test/account_detail_page_test.dart`
Expected: FAIL（`totpAlgorithmFromName` 未定义、详情页仍读旧字段/单 TOTP）

- [ ] **Step 3: 扩展 `TOTPService`**

修改 `lib/features/tools/totp_service.dart`：

1. 在文件顶部或 `TOTPService` 外增加顶层函数：

```dart
Algorithm totpAlgorithmFromName(String? name) {
  switch (name?.toUpperCase()) {
    case 'SHA256':
      return Algorithm.sha256;
    case 'SHA512':
      return Algorithm.sha512;
    default:
      return Algorithm.sha1;
  }
}
```

2. `generateTOTP` 改为：

```dart
  String generateTOTP(
    String secret, {
    int digits = _defaultDigits,
    int period = _defaultPeriod,
    Algorithm algorithm = Algorithm.sha1,
  }) {
    final counter = _getTimeCounter(period);
    return _generateHOTP(secret, counter, digits, algorithm);
  }
```

3. `validateTOTP` 增加 `Algorithm algorithm = Algorithm.sha1` 参数，循环内调用 `_generateHOTP(secret, counter + i, digits, algorithm)`。

4. `_generateHOTP` 改为接受 `Algorithm algorithm` 并按算法选择哈希：

```dart
  String _generateHOTP(
    String secret,
    int counter,
    int digits,
    Algorithm algorithm,
  ) {
    final key = _base32Decode(secret);
    final counterBytes = _intToBytes(counter);
    final Hmac hmac = Hmac(switch (algorithm) {
      Algorithm.sha1 => sha1,
      Algorithm.sha256 => sha256,
      Algorithm.sha512 => sha512,
    }, key);
    final digest = hmac.convert(counterBytes);
    final hash = digest.bytes;
    // 其余取偏移与取模逻辑保持不变
    final offset = hash[hash.length - 1] & 0x0F;
    final binary =
        ((hash[offset] & 0x7F) << 24) |
        ((hash[offset + 1] & 0xFF) << 16) |
        ((hash[offset + 2] & 0xFF) << 8) |
        (hash[offset + 3] & 0xFF);
    final otp = binary % _pow10(digits);
    return otp.toString().padLeft(digits, '0');
  }
```

5. `parseOTPAuthURI` 中的 `final algorithm = _parseAlgorithm(query['algorithm']);` 改为 `final algorithm = totpAlgorithmFromName(query['algorithm']);`，并删除私有 `_parseAlgorithm` 方法（保留 `_algorithmToString`）。

- [ ] **Step 4: 更新 `TotpPill`**

在 `totp_pill.dart` 中：

1. `TotpPill` 增加参数：

```dart
  final String secret;
  final int digits;
  final int period;
  final Algorithm algorithm;

  const TotpPill({
    super.key,
    required this.secret,
    this.digits = 6,
    this.period = 30,
    this.algorithm = Algorithm.sha1,
  });
```

2. `_refresh` 改为：

```dart
  void _refresh() {
    try {
      _code = _service.generateTOTP(
        widget.secret,
        digits: widget.digits,
        period: widget.period,
        algorithm: widget.algorithm,
      );
      _remaining = _service.getRemainingSeconds(period: widget.period);
      _valid = true;
    } catch (_) {
      _valid = false;
    }
  }
```

3. `build` 中 `if (!_valid || _code.length != 6)` 改为 `if (!_valid || _code.length != widget.digits)`；
   `CircularProgressIndicator` 的 `value: _remaining / 30` 改为 `_remaining / widget.period`。

- [ ] **Step 5: 更新 `EntryCardWidget`**

做三处替换：

1. 顶部 import 增加：

```dart
import '../../../tools/totp_service.dart';
```

2. `final totpSecret = switch (...) {...};` 替换为：

```dart
    final totp = switch (widget.entry) {
      LoginEntry l => l.primaryTotp,
      _ => null,
    };
```

3. `if (totpSecret != null) ...[ TotpPill(secret: totpSecret) ]` 替换为：

```dart
            if (totp != null && totp.secret.isNotEmpty) ...[
              const SizedBox(width: AppTokens.spaceS),
              TotpPill(
                secret: totp.secret,
                digits: totp.effectiveTotpDigits,
                period: totp.effectiveTotpPeriod,
                algorithm: totpAlgorithmFromName(totp.effectiveTotpAlgorithm),
              ),
            ],
```

- [ ] **Step 6: 更新 `EntryDetailPage`**

1. 状态区：把 `String? _totpCode; int? _totpRemainingSeconds;` 替换为：

```dart
  Map<String, _TotpDisplay> _totpDisplays = const {};
```

并在文件末尾新增：

```dart
class _TotpDisplay {
  final String code;
  final int remainingSeconds;

  const _TotpDisplay({required this.code, required this.remainingSeconds});
}
```

2. `initState` 改为：

```dart
  @override
  void initState() {
    super.initState();
    final entry = ref.read(vaultEntryByIdProvider(widget.entryId));
    if (entry is LoginEntry && entry.totpCredentials.isNotEmpty) {
      _startTotpTimer();
    }
  }
```

3. `_updateTotp` 替换为：

```dart
  void _updateTotp() {
    final entry = ref.read(vaultEntryByIdProvider(widget.entryId));
    if (entry is! LoginEntry) return;
    final service = TOTPService();
    final next = <String, _TotpDisplay>{};
    for (final c in entry.totpCredentials) {
      if (c.secret.isEmpty) continue;
      next[c.id] = _TotpDisplay(
        code: service.generateTOTP(
          c.secret,
          digits: c.effectiveTotpDigits,
          period: c.effectiveTotpPeriod,
          algorithm: totpAlgorithmFromName(c.effectiveTotpAlgorithm),
        ),
        remainingSeconds: service.getRemainingSeconds(
          period: c.effectiveTotpPeriod,
        ),
      );
    }
    if (mounted) {
      setState(() => _totpDisplays = next);
    }
  }
```

4. `build` 中内容区替换为：

```dart
                    _buildHero(entry),
                    ..._buildCredentialSection(entry),
                    ..._buildTotpSection(entry),
                    ..._buildRecoveryCodesSection(entry),
                    ..._buildOtherCredentialsSection(entry),
                    ..._buildArchivedPasswordsSection(entry),
                    ..._buildOrganizeSection(entry),
                    ..._buildNoteSection(entry),
                    _buildFooter(entry),
```

（删除旧的 `if (_totpCode != null && _totpRemainingSeconds != null) _buildTotpCard(...)`）

5. `_buildTotpCard` 替换为：

```dart
  Widget _buildTotpCard({
    required String label,
    required String code,
    required int remainingSeconds,
    required int period,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final progress = remainingSeconds / period;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceCard,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colorScheme.primary.withAlpha(46),
            colorScheme.surfaceCard.withAlpha(0),
          ],
          stops: const [0, 0.6],
        ),
        borderRadius: BorderRadius.circular(AppTokens.radiusL),
        border: Border.all(color: colorScheme.primary.withAlpha(82)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 46,
            height: 46,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 4,
                    backgroundColor: colorScheme.surfaceTrack,
                    color: colorScheme.primary,
                  ),
                ),
                Text(
                  '$remainingSeconds',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: colorScheme.primary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$label · 每 $period 秒刷新',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colorScheme.textMuted),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    MonoText(
                      code.substring(0, 3),
                      style: _totpCodeStyle(colorScheme),
                    ),
                    Text(
                      ' ',
                      style: _totpCodeStyle(
                        colorScheme,
                      ).copyWith(color: colorScheme.textFaint),
                    ),
                    MonoText(
                      code.substring(3),
                      style: _totpCodeStyle(colorScheme),
                    ),
                  ],
                ),
              ],
            ),
          ),
          _TotpCopyButton(value: code),
        ],
      ),
    );
  }
```

6. 在 `_buildCredentialSection` 之后增加：

```dart
  List<Widget> _buildTotpSection(VaultEntry entry) {
    if (entry is! LoginEntry || entry.totpCredentials.isEmpty) return const [];
    final cards = <Widget>[];
    for (final c in entry.totpCredentials) {
      final display = _totpDisplays[c.id];
      if (display == null || c.secret.isEmpty) continue;
      cards.add(
        _buildTotpCard(
          label: c.label,
          code: display.code,
          remainingSeconds: display.remainingSeconds,
          period: c.effectiveTotpPeriod,
        ),
      );
    }
    if (cards.isEmpty) return const [];
    return [_sectionLabel('两步验证'), ...cards];
  }

  List<Widget> _buildRecoveryCodesSection(VaultEntry entry) {
    if (entry is! LoginEntry) return const [];
    final groups = entry.credentials
        .where(
          (c) =>
              c.kind == CredentialKind.recoveryCodes && c.secret.isNotEmpty,
        )
        .toList();
    if (groups.isEmpty) return const [];
    final colorScheme = Theme.of(context).colorScheme;
    return [
      _sectionLabel('恢复码 / 备用码'),
      _fieldCard([
        for (final g in groups)
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 16),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            title: Text(
              g.label,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            children: [
              SelectableText(
                g.secret,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontFamily: AppTokens.monoFamily,
                  height: 1.6,
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: () async {
                    await ClipboardService().copySensitive(
                      g.secret,
                      label: g.label,
                    );
                    if (context.mounted) {
                      AppToast.show(context, '恢复码已复制（30 秒后自动清除）');
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('复制全部'),
                ),
              ),
            ],
          ),
      ]),
    ];
  }

  List<Widget> _buildOtherCredentialsSection(VaultEntry entry) {
    if (entry is! LoginEntry) return const [];
    final others = entry.credentials
        .where(
          (c) =>
              (c.kind == CredentialKind.apiKey ||
                  c.kind == CredentialKind.securityQuestion ||
                  c.kind == CredentialKind.custom) &&
              c.secret.isNotEmpty,
        )
        .toList();
    if (others.isEmpty) return const [];
    return [
      _sectionLabel('其他凭据'),
      _fieldCard([
        for (final c in others)
          FieldRow(label: c.label, value: c.secret, isSensitive: true),
      ]),
    ];
  }

  List<Widget> _buildArchivedPasswordsSection(VaultEntry entry) {
    if (entry is! LoginEntry) return const [];
    final archived = entry.archivedPasswords;
    if (archived.isEmpty) return const [];
    return [
      _sectionLabel('历史密码'),
      _fieldCard([
        ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          title: Text(
            '历史密码（${archived.length}）',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          children: [
            for (final c in archived)
              FieldRow(
                label: '${c.label} · ${_formatDate(c.archivedAt!)}',
                value: c.secret,
                isSensitive: true,
              ),
          ],
        ),
      ]),
    ];
  }
```

7. `_buildFieldRows` 的 `LoginEntry e => [...]` 分支替换为：

```dart
      LoginEntry e => _buildLoginRows(e),
```

并在类中增加：

```dart
  List<Widget> _buildLoginRows(LoginEntry e) {
    final primaryPassword = e.primaryPassword;
    return [
      if ((e.username ?? '').isNotEmpty)
        FieldRow(label: '用户名', value: e.username!),
      if ((e.email ?? '').isNotEmpty) FieldRow(label: '邮箱', value: e.email!),
      if ((e.url ?? '').isNotEmpty)
        FieldRow(
          label: '网址',
          value: e.url!,
          trailing: IconButton(
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            tooltip: '打开链接',
            onPressed: () async {
              final uri = Uri.parse(e.url!);
              if (await canLaunchUrl(uri)) {
                await launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
          ),
        ),
      if (primaryPassword != null && primaryPassword.secret.isNotEmpty)
        FieldRow(
          label: '密码',
          value: primaryPassword.secret,
          isSensitive: true,
          footer: _buildStrengthBar(primaryPassword.secret),
        ),
    ];
  }
```

- [ ] **Step 7: 更新 `vault_page.dart` 与 `favorites_page.dart` 的复制逻辑**

两个文件中的 `_copyPrimaryField` / `copyPrimaryField` 的 switch 分支：

`vault_page.dart`：

```dart
      LoginEntry l when (l.primaryPassword?.secret ?? '').isNotEmpty =>
        l.primaryPassword!.secret,
```

`favorites_page.dart`：

```dart
        LoginEntry l when (l.primaryPassword?.secret ?? '').isNotEmpty =>
          l.primaryPassword!.secret,
```

- [ ] **Step 8: 更新 `tools_page.dart` 密码健康**

把 `_analyze` 方法整体替换为：

```dart
  _PasswordHealth _analyze(List<VaultEntry> entries) {
    final items = <(LoginEntry, AccountCredential)>[];
    for (final entry in entries.whereType<LoginEntry>()) {
      for (final password in entry.activePasswords) {
        if (password.secret.isNotEmpty) items.add((entry, password));
      }
    }
    final byPassword = <String, List<(LoginEntry, AccountCredential)>>{};
    for (final item in items) {
      byPassword.putIfAbsent(item.$2.secret, () => []).add(item);
    }

    final now = DateTime.now();
    var weak = 0;
    var duplicate = 0;
    var stale = 0;
    final issues = <(VaultEntry, String)>[];

    for (final item in items) {
      final entry = item.$1;
      final credential = item.$2;
      final password = credential.secret;
      final group = byPassword[password]!;
      final days = now.difference(entry.updatedAt).inDays;
      final isWeak = PasswordGenerator.calculateStrength(password) < 40;
      final isDuplicate = group.length > 1;
      final isStale = days >= 90;

      if (isWeak) weak++;
      if (isDuplicate) duplicate++;
      if (isStale) stale++;

      if (issues.length >= 3) continue;

      if (isWeak) {
        issues.add((entry, isStale ? '弱密码 · $days 天未更新' : '弱密码'));
      } else if (isDuplicate) {
        final other = group.firstWhere(
          (other) =>
              other.$1.id != entry.id || other.$2.id != credential.id,
          orElse: () => item,
        );
        issues.add((entry, '与「${other.$1.title}」密码重复'));
      } else if (isStale) {
        issues.add((entry, '$days 天未更新'));
      }
    }

    return _PasswordHealth(
      weak: weak,
      duplicate: duplicate,
      stale: stale,
      issues: issues,
    );
  }
```

- [ ] **Step 9: 更新 `entry_type_helper.dart`**

把 `EntryType.login => '登录凭证'` 改为 `EntryType.login => '账号'`。

- [ ] **Step 10: 运行测试与静态分析**

Run: `flutter analyze && flutter test`
Expected: PASS（注意：详情页测试结束时已 `pumpWidget(const SizedBox())`，避免 Timer 泄漏）

- [ ] **Step 11: 提交**

```bash
git add lib/features/tools/totp_service.dart lib/features/vault/presentation/widgets/totp_pill.dart lib/features/vault/presentation/widgets/entry_card_widget.dart lib/features/vault/presentation/entry_detail_page.dart lib/features/vault/presentation/vault_page.dart lib/features/vault/presentation/favorites_page.dart lib/features/tools/presentation/tools_page.dart lib/features/vault/presentation/widgets/entry_type_helper.dart test/totp_service_test.dart test/account_detail_page_test.dart
git commit -m "feat(app): account detail, list and tools use credential attachments"
```

---

### Task 5: 核心切换（移除旧字段、备份 schema v3、核心测试更新）

**Files:**
- Modify: `packages/vaultly_core/lib/src/vault/vault_entry.dart`
- Modify: `packages/vaultly_core/lib/src/vault/encryption/login_encryption_strategy.dart`
- Modify: `packages/vaultly_core/lib/src/sync/backup_payload.dart`
- Modify: `packages/vaultly_core/test/vault_entry_baseline_test.dart`
- Modify: `packages/vaultly_core/test/encryption_strategy_test.dart`
- Modify: `packages/vaultly_core/test/backup_payload_test.dart`
- Modify: `packages/vaultly_core/test/account_credential_test.dart`

- [ ] **Step 1: 先把旧字段从 `LoginEntry` 删掉**

在 `vault_entry.dart` 中：

1. 删除 `LoginEntry` 的 `password` / `totpSecret` 字段声明。
2. `.base` 构造与常量构造删除这两个参数。
3. `fromJson` 改为（不再把旧字段挂在对象上，只用于 lift）：

```dart
  factory LoginEntry.fromJson(Map<String, dynamic> json) {
    final b = VaultBaseData.fromJson(json);
    final parsed = _parseCredentialList(json['credentials']);
    final credentials = parsed.isEmpty
        ? _liftLegacyCredentials(b, json)
        : parsed;
    return LoginEntry.base(
      b,
      username: json['username'] as String?,
      email: json['email'] as String?,
      url: json['url'] as String?,
      notes: json['notes'] as String?,
      credentials: credentials,
    );
  }
```

4. `copyWith` 删除 `password` / `clearPassword` / `totpSecret` / `clearTotpSecret` 参数及返回构造中的对应传参。
5. `toJson` 删除 `'password'` 与 `'totpSecret'` 两个键。
6. `_fieldsEqual` 删除这两个字段比较；`hashCode` 删除对应参数。
7. `_liftLegacyCredentials` 保留不变（继续读 `json['password']` / `json['totpSecret']`）。

- [ ] **Step 2: 加密策略改为只解密旧字段**

`login_encryption_strategy.dart` 的 `getFieldValue` 中：

```dart
    return switch (fieldName) {
      'password' || 'totpSecret' => null,
      'credentials' => loginEntry.credentials.isEmpty
          ? null
          : jsonEncode(
              loginEntry.credentials.map((e) => e.toJson()).toList(),
            ),
      'notes' => loginEntry.notes,
      'username' => loginEntry.username,
      'email' => loginEntry.email,
      _ => null,
    };
```

`encryptedFieldMap` 保留 `'password'` / `'totpSecret'`（读取期解密需要），不要删除。

- [ ] **Step 3: 备份 schema 升 3**

在 `backup_payload.dart` 中：

```dart
  /// 当前写入的格式版本
  ///
  /// v1 → v2：墓碑进合并；v2 → v3：登录条目改为 `credentials` 附庸列表。
  static const int currentSchema = 3;
```

`decode` 保持 `version > currentSchema` 抛 `BackupVersionException`；无需改 `_rawEntries`（v3 沿用 `vault.entries` 外层）。

- [ ] **Step 4: 更新核心测试**

1. `vault_entry_baseline_test.dart` 中 `LoginEntry` 往返测试改为：

```dart
    test('LoginEntry 往返保留身份字段与凭据附庸', () {
      final t0 = DateTime(2026);
      final entry = LoginEntry(
        id: 'l1',
        title: 'Google',
        createdAt: t0,
        updatedAt: t0,
        username: 'u',
        email: 'e@x.com',
        url: 'https://x.com',
        notes: 'n',
        credentials: [
          AccountCredential(
            id: 'p1',
            kind: CredentialKind.password,
            label: '当前密码',
            secret: 'p',
            isPrimary: true,
            createdAt: t0,
            updatedAt: t0,
          ),
          AccountCredential(
            id: 't1',
            kind: CredentialKind.totp,
            label: '主验证器',
            secret: 'SECRET',
            isPrimary: true,
            createdAt: t0,
            updatedAt: t0,
          ),
        ],
      );

      final restored = LoginEntry.fromJson(entry.toJson());

      expect(restored.username, 'u');
      expect(restored.email, 'e@x.com');
      expect(restored.url, 'https://x.com');
      expect(restored.notes, 'n');
      expect(restored.primaryPassword?.secret, 'p');
      expect(restored.primaryTotp?.secret, 'SECRET');
      expect(restored.type, EntryType.login);
    });
```

2. `encryption_strategy_test.dart` 整个 `group('FieldBasedEncryptionStrategy 加密往返', ...)` 替换为以下用例（保留文件内其他银行卡用例；把 LoginEntry 相关 4 个 test 改写）：

```dart
void main() {
  group('FieldBasedEncryptionStrategy 加密往返', () {
    final key = CryptoService.generateKey();
    final t0 = DateTime(2026);

    AccountCredential cred(
      String id,
      CredentialKind kind,
      String secret, {
      bool isPrimary = true,
    }) => AccountCredential(
      id: id,
      kind: kind,
      label: id,
      secret: secret,
      isPrimary: isPrimary,
      createdAt: t0,
      updatedAt: t0,
    );

    LoginEntry login({List<AccountCredential>? credentials}) => LoginEntry(
      id: 'test-id',
      title: '测试账号',
      createdAt: t0,
      updatedAt: t0,
      username: 'alice',
      email: 'alice@example.com',
      notes: 'secret note',
      credentials:
          credentials ??
          [
            cred('p1', CredentialKind.password, 'SuperSecret123!'),
            cred('t1', CredentialKind.totp, 'JBSWY3DPEHPK3PXP'),
          ],
    );

    test('加密后 JSON 不得包含明文密码 / TOTP / credentials', () {
      final encrypted = const LoginEncryptionStrategy().encryptFields(
        login(),
        key,
      );

      expect(encrypted.containsKey('credentials'), isFalse);
      expect(encrypted.containsKey('password'), isFalse);
      expect(encrypted.containsKey('totpSecret'), isFalse);
      expect(encrypted.containsKey('notes'), isFalse);
      expect(encrypted.containsKey('username'), isFalse);
      expect(encrypted.containsKey('email'), isFalse);
      expect(encrypted.containsKey('credentialsEncrypted'), isTrue);
      expect(encrypted.containsKey('notesEncrypted'), isTrue);
      expect(encrypted.containsKey('usernameEncrypted'), isTrue);
      expect(encrypted.containsKey('emailEncrypted'), isTrue);
    });

    test('解密后能恢复附庸（完整持久化往返）', () {
      const strategy = LoginEncryptionStrategy();
      final persisted = strategy.encryptFields(login(), key);
      final decryptedJson = Map<String, dynamic>.from(persisted);
      strategy.decryptFields(decryptedJson, key);
      final decrypted = LoginEntry.fromJson(decryptedJson);

      expect(decrypted.primaryPassword?.secret, 'SuperSecret123!');
      expect(decrypted.primaryTotp?.secret, 'JBSWY3DPEHPK3PXP');
    });

    test('旧 v2 密文字段可解密并抬升为附庸', () {
      const strategy = LoginEncryptionStrategy();
      final legacyJson = <String, dynamic>{
        'id': 'legacy',
        'title': '旧账号',
        'createdAt': t0.toIso8601String(),
        'updatedAt': t0.toIso8601String(),
        'type': 'login',
        'passwordEncrypted': CryptoService.encrypt(
          'LegacyP@ss!',
          key,
        ).toJson(),
        'totpSecretEncrypted': CryptoService.encrypt(
          'JBSWY3DPEHPK3PXP',
          key,
        ).toJson(),
      };

      strategy.decryptFields(legacyJson, key);
      final entry = LoginEntry.fromJson(legacyJson);

      expect(entry.primaryPassword?.secret, 'LegacyP@ss!');
      expect(entry.primaryTotp?.secret, 'JBSWY3DPEHPK3PXP');
    });

    test('错误密钥解密应抛出异常', () {
      const strategy = LoginEncryptionStrategy();
      final persisted = strategy.encryptFields(login(), key);
      final wrongKey = CryptoService.generateKey();

      expect(
        () => strategy.decryptFields(persisted, wrongKey),
        throwsA(isA<Exception>()),
      );
    });

    test('旧格式（明文与密文并存）数据解密时以密文为准', () {
      final strategy = const LoginEncryptionStrategy();
      final persisted = strategy.encryptFields(
        login(
          credentials: [
            cred('p1', CredentialKind.password, 'SuperSecret123!'),
          ],
        ),
        key,
      );
      persisted['credentials'] = '[{"id":"fake"}]';

      strategy.decryptFields(persisted, key);
      final decrypted = LoginEntry.fromJson(persisted);

      expect(decrypted.primaryPassword?.secret, 'SuperSecret123!');
    });

    test('银行卡加密后 JSON 不得包含明文卡号与 CVV', () {
      final entry = BankCardEntry(
        id: 'card-id',
        title: '测试银行卡',
        createdAt: t0,
        updatedAt: t0,
        cardNumber: '6222 0000 1234 5678',
        cvv: '123',
      );
      final encrypted = const BankCardEncryptionStrategy().encryptFields(
        entry,
        key,
      );
      expect(encrypted.containsKey('cardNumber'), isFalse);
      expect(encrypted.containsKey('cvv'), isFalse);
      expect(encrypted.containsKey('cardNumberEncrypted'), isTrue);
      expect(encrypted.containsKey('cvvEncrypted'), isTrue);
    });

    test('银行卡完整往返后恢复原始卡号', () {
      final entry = BankCardEntry(
        id: 'card-id',
        title: '测试银行卡',
        createdAt: t0,
        updatedAt: t0,
        cardNumber: '6222 0000 1234 5678',
        cvv: '123',
      );
      const strategy = BankCardEncryptionStrategy();
      final persistedJson = strategy.encryptFields(entry, key);
      final decryptedJson = Map<String, dynamic>.from(persistedJson);
      strategy.decryptFields(decryptedJson, key);
      final decrypted = BankCardEntry.fromJson(decryptedJson);
      expect(decrypted.cardNumber, '6222 0000 1234 5678');
      expect(decrypted.cvv, '123');
    });
  });
}
```

3. `backup_payload_test.dart`：

- `login(...)` 辅助函数改为使用附庸：

```dart
  LoginEntry login(String id, {DateTime? updatedAt, String? title}) =>
      LoginEntry(
        id: id,
        title: title ?? '条目 $id',
        createdAt: t0,
        updatedAt: updatedAt ?? t0,
        username: 'alice',
        credentials: [
          AccountCredential(
            id: '$id-p1',
            kind: CredentialKind.password,
            label: '当前密码',
            secret: 'P@ss!',
            isPrimary: true,
            createdAt: t0,
            updatedAt: t0,
          ),
        ],
      );
```

- 测试标题「声明 schemaVersion 2」改为「声明 schemaVersion 3」，断言保持 `BackupPayload.currentSchema`。
- `BackupPayload.decode({'schemaVersion': 2})` 的测试仍有效（v2 无 entries 抛 FormatException）。
- 新增一条 v2 旧备份迁移测试：

```dart
    test('v2 旧备份里的登录标量字段解码为附庸', () {
      final legacy = {
        'schemaVersion': 2,
        'exportTime': '2026-01-01T00:00:00.000',
        'vault': {
          'entries': [
            {
              'id': 'old',
              'title': '旧账号',
              'createdAt': t0.toIso8601String(),
              'updatedAt': t0.toIso8601String(),
              'type': 'login',
              'username': 'alice',
              'password': 'OldP@ss!',
              'totpSecret': 'JBSWY3DPEHPK3PXP',
            },
          ],
        },
      };

      final contents = BackupPayload.decode(legacy);
      final entry = contents.entries.single as LoginEntry;
      expect(entry.primaryPassword?.secret, 'OldP@ss!');
      expect(entry.primaryTotp?.secret, 'JBSWY3DPEHPK3PXP');
    });
```

4. `account_credential_test.dart` 无需改动：其 `LoginEntry` 往返与旧 JSON 抬升用例在移除旧字段后仍然成立。

- [ ] **Step 5: 运行核心测试**

Run: `cd packages/vaultly_core && dart test`
Expected: PASS

- [ ] **Step 6: 提交**

```bash
git add packages/vaultly_core/lib/src/vault/vault_entry.dart packages/vaultly_core/lib/src/vault/encryption/login_encryption_strategy.dart packages/vaultly_core/lib/src/sync/backup_payload.dart packages/vaultly_core/test/vault_entry_baseline_test.dart packages/vaultly_core/test/encryption_strategy_test.dart packages/vaultly_core/test/backup_payload_test.dart
git commit -m "feat(core)!: migrate login entries to embedded credentials and schema v3"
```

---

### Task 6: App 本地 schema v3、旧数据迁移与全部测试更新

**Files:**
- Modify: `lib/features/vault/data/vault_service.dart`
- Modify: `lib/features/vault/presentation/add_entry_page.dart`（删除兼容镜像参数）
- Modify: `test/helpers/mock_secure_storage.dart`（加测试工厂）
- Modify: `test/vault_service_baseline_test.dart`
- Modify: `test/vault_atomic_write_test.dart`
- Modify: `test/vault_tombstone_test.dart`
- Modify: `test/dek_key_hierarchy_test.dart`
- Modify: `test/trash_page_test.dart`
- Modify: `test/dek_half_migration_repro_test.dart`

- [ ] **Step 1: 先改 `VaultService` 版本号**

`lib/features/vault/data/vault_service.dart`：

```dart
  /// 本地存储格式版本
  ///
  /// v1 → v2：条目增加 `deletedAt` 墓碑字段（ADR-006 R3）。
  /// v2 → v3：登录条目改为内嵌 `credentials` 附庸列表。
  /// 读取时高于本值一律拒绝（见 [VaultException.schemaVersionUnsupported]）。
  static const int currentSchemaVersion = 3;
```

- [ ] **Step 2: 删除 `add_entry_page.dart` 的旧镜像参数**

在 `_persistEntry` 的 `LoginEntry(` 调用中删除：

```dart
          password: _c.password.text.isNotEmpty ? _c.password.text : null,
          totpSecret: primaryTotp?.secret,
```

并删除不再使用的 `primaryTotp` 查找循环（`AccountCredential? primaryTotp; ...`）。

- [ ] **Step 3: 在测试辅助文件加工厂**

在 `test/helpers/mock_secure_storage.dart` 顶部增加 import 与工厂：

```dart
import 'package:vaultly_core/vaultly_core.dart';
```

```dart
/// 构造一条带主密码附庸的登录条目（测试用）。
LoginEntry testLoginEntry({
  required String id,
  String title = '登录条目',
  String? username,
  String password = 'P@ss!',
  String? totpSecret,
  DateTime? createdAt,
  DateTime? updatedAt,
  List<AccountCredential> extraCredentials = const [],
}) {
  final c = createdAt ?? DateTime(2026, 1, 1);
  final u = updatedAt ?? c;
  return LoginEntry(
    id: id,
    title: title,
    createdAt: c,
    updatedAt: u,
    username: username,
    credentials: [
      AccountCredential(
        id: '$id-password',
        kind: CredentialKind.password,
        label: '当前密码',
        secret: password,
        isPrimary: true,
        createdAt: c,
        updatedAt: u,
      ),
      if (totpSecret != null && totpSecret.isNotEmpty)
        AccountCredential(
          id: '$id-totp',
          kind: CredentialKind.totp,
          label: '主验证器',
          secret: totpSecret,
          isPrimary: true,
          createdAt: c,
          updatedAt: u,
        ),
      ...extraCredentials,
    ],
  );
}
```

- [ ] **Step 4: 更新各 App 测试的 `LoginEntry` 构造与断言**

1. `test/vault_service_baseline_test.dart`：

- `login` 辅助函数改为：

```dart
  VaultEntry login({String id = 'login-1', String password = 'P@ss!'}) =>
      testLoginEntry(id: id, username: 'alice', password: password);
```

- 「addEntry 后加密持久化」测试断言改为：

```dart
      expect(entries.first['password'], isNull, reason: '明文 password 不得落盘');
      expect(entries.first['credentials'], isNull, reason: '明文 credentials 不得落盘');
      expect(entries.first['credentialsEncrypted'], isNotNull);
```

- 「roundtrip」测试的 `expect(loaded.password, 'P@ss!');` 改为：

```dart
      expect((loaded as LoginEntry).primaryPassword?.secret, 'P@ss!');
```

（注意前一行的 `expect(loaded, isA<LoginEntry>());` 保留，之后 `loaded as LoginEntry`。）

2. `test/vault_atomic_write_test.dart`：`login` 辅助函数替换为：

```dart
  VaultEntry login(String id) =>
      testLoginEntry(id: id, title: '条目 $id', username: 'user-$id', password: 'secret-$id');
```

3. `test/vault_tombstone_test.dart`：

- `login` 辅助函数替换为：

```dart
  VaultEntry login({String id = 'login-1', DateTime? updatedAt}) =>
      testLoginEntry(id: id, updatedAt: updatedAt);
```

- 在 `group('本地存储版本闸门', ...)`（或文件末尾 `main` 内）增加迁移测试：

```dart
  test('读取本地 v2 旧负载：password 密文抬升为附庸，保存后写 v3 且不留旧标量', () async {
    final key = testKey();
    final encryptedPassword = CryptoService.encrypt('P@ss!', key).toJson();
    storage.store['vault_data'] = jsonEncode({
      'schemaVersion': 2,
      'entries': [
        {
          'id': 'legacy-1',
          'title': '旧登录',
          'createdAt': '2026-01-01T00:00:00.000',
          'updatedAt': '2026-01-01T00:00:00.000',
          'type': 'login',
          'username': 'alice',
          'passwordEncrypted': encryptedPassword,
        },
      ],
      'updatedAt': '2026-01-01T00:00:00.000',
    });

    final service = freshService();
    service.setEncryptionKey(key);
    await service.loadVault();

    final loaded = (await service.getEntry('legacy-1')) as LoginEntry;
    expect(loaded.primaryPassword?.secret, 'P@ss!');

    await service.saveVault();
    final json = persistedVaultJson(storage);
    expect(json['schemaVersion'], 3);
    final persisted = (json['entries'] as List).single as Map<String, dynamic>;
    expect(persisted.containsKey('password'), isFalse);
    expect(persisted.containsKey('passwordEncrypted'), isFalse);
    expect(persisted.containsKey('credentials'), isFalse);
    expect(persisted.containsKey('credentialsEncrypted'), isTrue);
  });
```

4. `test/dek_key_hierarchy_test.dart`：

- `login` 辅助函数替换为：

```dart
  VaultEntry login(String id, String password) =>
      testLoginEntry(id: id, title: '条目 $id', username: 'user-$id', password: password);
```

- `cipherOf` 中 `['passwordEncrypted']` 改为 `['credentialsEncrypted']`。

5. `test/trash_page_test.dart`：`login` 辅助函数替换为：

```dart
  VaultEntry login(String id, String title) =>
      testLoginEntry(id: id, title: title, username: 'alice');
```

6. `test/dek_half_migration_repro_test.dart`：`login` 辅助函数替换为：

```dart
  VaultEntry login(String id) =>
      testLoginEntry(id: id, title: '条目 $id', username: 'u-$id', password: 'p-$id');
```

- [ ] **Step 5: 全局搜索旧字段残留**

Run:

```bash
grep -rn "\.password\b\|\.totpSecret\b\|password: _c\|totpSecret: _c" lib test packages/vaultly_core/test
```

Expected：只出现 `sync_models` 的 WebDAV `password`、`auth_service` 主密码相关、`test` 中 `seedLegacyInstall(password: ...)` 等无关项；不能出现 `LoginEntry.password` / `LoginEntry.totpSecret`。

- [ ] **Step 6: 运行完整 Flutter 测试与静态分析**

Run: `flutter analyze && flutter test`
Expected: No issues found；All tests passed

- [ ] **Step 7: 运行核心测试与工具门禁**

Run:

```bash
cd packages/vaultly_core && dart test
cd ../.. && dart run tool/wiring_check.dart && dart run tool/code_catalog_check.dart
```

Expected：全部 exit 0（`wiring_check` 允许当前上限；`code_catalog_check` 未登记 0）

- [ ] **Step 8: 提交**

```bash
git add lib/features/vault/data/vault_service.dart lib/features/vault/presentation/add_entry_page.dart test/helpers/mock_secure_storage.dart test/vault_service_baseline_test.dart test/vault_atomic_write_test.dart test/vault_tombstone_test.dart test/dek_key_hierarchy_test.dart test/trash_page_test.dart test/dek_half_migration_repro_test.dart
git commit -m "feat(app)!: bump local schema to v3 and migrate legacy login data"
```

---

### Task 7: 文档收尾与门禁

**Files:**
- Modify: `docs/data-models.md`
- Modify: `docs/security.md`
- Modify: `docs/design/03-修复方案.md`

- [ ] **Step 1: 更新数据模型文档**

在 `docs/data-models.md` 中：
- §1 模型总览新增 `AccountCredential` / `CredentialKind`（归属 vaultly_core，`packages/vaultly_core/lib/src/vault/vault_entry.dart`）。
- §2.2 `LoginEntry` 字段列改为：`username` `email` `url` `notes` + `credentials`；说明旧 `password`/`totpSecret` 只在读取 v2 时抬升。
- §3 本地存储 schemaVersion 改为 3；补充 v2→v3 迁移规则（password→主密码附庸、totpSecret→主 TOTP 附庸，`credentialsEncrypted` 落盘）。
- §7 备份负载当前 `schemaVersion = 3`，外层结构沿用 v2 `{schemaVersion, exportTime, vault.entries}`；旧版读 v3 fail-closed。

- [ ] **Step 2: 更新安全文档**

在 `docs/security.md` 的数据结构/版本章节：
- 说明 `credentials` 整段 JSON 经 AES-256-GCM 加密为 `credentialsEncrypted` 后落盘，明文 `credentials` 字段被移除；
- schema 版本闸门数值改为 3（本地与备份）。

- [ ] **Step 3: 回填设计批次进度**

在 `docs/design/03-修复方案.md` §6 进度表把批 10 行改为：

```markdown
| 10 | 账号中心附庸（设计见 `08-账号中心设计.md`） | ✅ 已完成（提交见下列哈希） | <本次任务实际提交哈希> |
```

（用 `git log --oneline -1` 填入实际哈希；把「本轮只做设计：上表没有任何 ✅」改为「批 0/1/2/3/9 未开工；批 10 已落地」。）

- [ ] **Step 4: 跑文档门禁**

Run:

```bash
node docs/caption/check_refs.mjs
node docs/caption/check_codes.mjs
```

Expected：`OK: 0 条失效引用`；`OK: 每个码都有本目录之外的出处`

- [ ] **Step 5: 提交**

```bash
git add docs/data-models.md docs/security.md docs/design/03-修复方案.md
git commit -m "docs: document account credential model and schema v3"
```

---

## 最终验收清单

- [ ] `cd packages/vaultly_core && dart test` 全绿
- [ ] `flutter analyze` 无问题
- [ ] `flutter test` 全绿（含 `test/account_credential_test.dart`、`test/account_form_logic_test.dart`、`test/account_detail_page_test.dart`、`test/totp_service_test.dart`）
- [ ] `dart run tool/wiring_check.dart` exit 0
- [ ] `dart run tool/code_catalog_check.dart` exit 0
- [ ] `node docs/caption/check_refs.mjs` 与 `check_codes.mjs` 均 exit 0
- [ ] 对应 `docs/design/08-账号中心设计.md` §7 的 A1–A6：A1 旧数据抬升（`test/vault_tombstone_test.dart` 新增用例）、A2 多 TOTP（`test/account_detail_page_test.dart`）、A3 更换密码归档（`test/account_form_logic_test.dart`）、A4 恢复码折叠（详情页测试）、A5 v3 闸门（既有版本闸门测试 + backup_core 测试）、A6 逆断言（既有银行卡/笔记/身份测试 + 搜索不匹配 secret）
