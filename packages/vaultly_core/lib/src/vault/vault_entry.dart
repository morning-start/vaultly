import 'dart:convert';

/// 保险库条目类型。
///
/// 这些类型用于驱动页面表单、列表展示和字段级加密逻辑。
enum EntryType { login, bankCard, secureNote, identity, custom }

enum CardType { visa, mastercard, amex, discover, jcb, unionPay, other }

enum FieldType { text, hidden, date, url, email, phone, number }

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

  /// 恢复码中已标记「使用过」的条目（保存去空白后的码值）。
  ///
  /// 仅对 [CredentialKind.recoveryCodes] 有意义；旧数据缺省为空列表。
  final List<String> usedRecoveryCodes;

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
    this.usedRecoveryCodes = const [],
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
    List<String>? usedRecoveryCodes,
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
    usedRecoveryCodes: usedRecoveryCodes ?? this.usedRecoveryCodes,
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
        usedRecoveryCodes:
            (json['usedRecoveryCodes'] as List<dynamic>?)
                ?.map((e) => e as String)
                .toList() ??
            const [],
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
    if (usedRecoveryCodes.isNotEmpty) 'usedRecoveryCodes': usedRecoveryCodes,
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
          _sameStringList(other.usedRecoveryCodes, usedRecoveryCodes) &&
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
    Object.hashAll(usedRecoveryCodes),
    createdAt,
    updatedAt,
  );
}

bool _sameStringList(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 自定义字段数据结构（不可变）。
///
/// 支持普通文本、隐藏值、日期、网址、邮箱、手机号和数字等字段。
class CustomField {
  final String name;
  final String value;
  final FieldType type;
  final bool isSecret;

  const CustomField({
    required this.name,
    required this.value,
    this.type = FieldType.text,
    this.isSecret = false,
  });

  factory CustomField.fromJson(Map<String, dynamic> json) => CustomField(
    name: json['name'] as String,
    value: json['value'] as String,
    type: FieldType.values.firstWhere(
      (e) => e.name == json['type'],
      orElse: () => FieldType.text,
    ),
    isSecret: json['isSecret'] as bool? ?? false,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'value': value,
    'type': type.name,
    'isSecret': isSecret,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CustomField &&
          other.name == name &&
          other.value == value &&
          other.type == type &&
          other.isSecret == isSecret;

  @override
  int get hashCode => Object.hash(name, value, type, isSecret);
}

/// fromJson 共享的 base 字段包（消重辅助）。
///
/// 各子类工厂从持久化 JSON 解析出公共字段后，
/// 经由 `_base` 命名构造转发，避免 base 字段解析模板重复 5 遍。
class VaultBaseData {
  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final EntryType type;
  final List<CustomField> customFields;
  final List<String> tags;
  final bool isFavorite;
  final String? folderId;

  /// 墓碑标记：非 null 表示条目已被删除，等待合并后再物理清除。
  ///
  /// 见 ADR-006 R3：删除必须作为一次「更新」参与同步，否则其他设备上的
  /// 副本会在下一次合并时把条目复活。旧备份缺这个字段 → 默认 null。
  final DateTime? deletedAt;

  const VaultBaseData({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.type = EntryType.custom,
    this.customFields = const [],
    this.tags = const [],
    this.isFavorite = false,
    this.folderId,
    this.deletedAt,
  });

  factory VaultBaseData.fromJson(Map<String, dynamic> json) => VaultBaseData(
    id: json['id'] as String,
    title: json['title'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    updatedAt: DateTime.parse(json['updatedAt'] as String),
    type: EntryType.values.firstWhere(
      (e) => e.name == json['type'],
      orElse: () => EntryType.custom,
    ),
    customFields:
        (json['customFields'] as List<dynamic>?)
            ?.map((e) => CustomField.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const [],
    tags: (json['tags'] as List<dynamic>?)?.cast<String>() ?? const [],
    isFavorite: json['isFavorite'] as bool? ?? false,
    folderId: json['folderId'] as String?,
    deletedAt: json['deletedAt'] != null
        ? DateTime.tryParse(json['deletedAt'] as String)
        : null,
  );
}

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

bool _sameCredentials(List<AccountCredential> a, List<AccountCredential> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 保险库基础条目（不可变）。
///
/// 作为各类条目的公共父类，保存通用元数据、标签、收藏标记和自定义字段。
/// 所有字段均为 final：任何变更通过 [copyWith] 生成新实例，
/// 保证被 Provider/UI 共享的内存态引用不会被就地篡改。
class VaultEntry {
  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final EntryType type;
  final List<CustomField> customFields;
  final List<String> tags;
  final bool isFavorite;
  final String? folderId;

  /// 墓碑标记：非 null 表示已删除（进入回收站），仍参与同步与持久化。
  final DateTime? deletedAt;

  VaultEntry.base(VaultBaseData b)
    : this(
        id: b.id,
        title: b.title,
        createdAt: b.createdAt,
        updatedAt: b.updatedAt,
        type: b.type,
        customFields: b.customFields,
        tags: b.tags,
        isFavorite: b.isFavorite,
        folderId: b.folderId,
        deletedAt: b.deletedAt,
      );

  const VaultEntry({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.type = EntryType.custom,
    this.customFields = const [],
    this.tags = const [],
    this.isFavorite = false,
    this.folderId,
    this.deletedAt,
  });

  /// 是否为墓碑（已删除，在回收站里等待清除）
  bool get isDeleted => deletedAt != null;

  /// 返回刷新更新时间的新实例（原实例不变）。
  VaultEntry withUpdatedTimestamp({DateTime? at}) =>
      copyWith(updatedAt: at ?? DateTime.now());

  VaultEntry copyWith({
    String? title,
    DateTime? updatedAt,
    List<CustomField>? customFields,
    List<String>? tags,
    bool? isFavorite,
    String? folderId,
    bool clearFolderId = false,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) => VaultEntry(
    id: id,
    title: title ?? this.title,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    type: type,
    customFields: customFields ?? this.customFields,
    tags: tags ?? this.tags,
    isFavorite: isFavorite ?? this.isFavorite,
    folderId: clearFolderId ? null : (folderId ?? this.folderId),
    deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
  );

  factory VaultEntry.fromJson(Map<String, dynamic> json) =>
      VaultEntry.base(VaultBaseData.fromJson(json));

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'type': type.name,
    'customFields': customFields.map((e) => e.toJson()).toList(),
    'tags': tags,
    'isFavorite': isFavorite,
    'folderId': folderId,
    'deletedAt': deletedAt?.toIso8601String(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is VaultEntry &&
          runtimeType == other.runtimeType &&
          other.id == id &&
          other.title == title &&
          other.updatedAt == updatedAt &&
          other.type == type &&
          other.isFavorite == isFavorite &&
          other.folderId == folderId &&
          other.deletedAt == deletedAt;

  @override
  int get hashCode =>
      Object.hash(id, title, updatedAt, type, isFavorite, deletedAt);
}

class LoginEntry extends VaultEntry {
  final String? username;
  final String? email;
  final String? url;
  final String? notes;
  final List<AccountCredential> credentials;

  LoginEntry.base(
    super.b, {
    this.username,
    this.email,
    this.url,
    this.notes,
    this.credentials = const [],
  }) : super.base();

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
    this.url,
    this.notes,
    this.credentials = const [],
  });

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

  @override
  LoginEntry copyWith({
    String? title,
    DateTime? updatedAt,
    List<CustomField>? customFields,
    List<String>? tags,
    bool? isFavorite,
    String? folderId,
    bool clearFolderId = false,
    String? username,
    String? email,
    String? url,
    String? notes,
    List<AccountCredential>? credentials,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) => LoginEntry(
    id: id,
    title: title ?? this.title,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    type: type,
    customFields: customFields ?? this.customFields,
    tags: tags ?? this.tags,
    isFavorite: isFavorite ?? this.isFavorite,
    folderId: clearFolderId ? null : (folderId ?? this.folderId),
    deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    username: username ?? this.username,
    email: email ?? this.email,
    url: url ?? this.url,
    notes: notes ?? this.notes,
    credentials: credentials ?? this.credentials,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'username': username,
    'email': email,
    'url': url,
    'notes': notes,
    'credentials': credentials.map((e) => e.toJson()).toList(),
  };

  bool _fieldsEqual(LoginEntry other) =>
      other.username == username &&
      other.email == email &&
      other.url == url &&
      other.notes == notes &&
      _sameCredentials(other.credentials, credentials);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LoginEntry && super == other && _fieldsEqual(other);

  @override
  int get hashCode => Object.hash(
    super.hashCode,
    username,
    email,
    url,
    notes,
    Object.hashAll(credentials),
  );
}

extension AccountCredentialRecoveryCodes on AccountCredential {
  /// 恢复码逐行拆出的有效码值（去首尾空白、忽略空行）。
  List<String> get recoveryCodeLines => kind != CredentialKind.recoveryCodes
      ? const []
      : secret
            .split(RegExp(r'\r?\n'))
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList();

  bool isRecoveryCodeUsed(String code) => usedRecoveryCodes.contains(code);
}

extension LoginEntryCredentials on LoginEntry {
  /// 活跃（未归档）密码，主密码排第一。
  List<AccountCredential> get activePasswords {
    final active = credentials
        .where((c) => c.kind == CredentialKind.password && !c.isArchived)
        .toList();
    final primary = active.where((c) => c.isPrimary).toList();
    if (primary.isEmpty) return active;
    return [primary.first, ...active.where((c) => c.id != primary.first.id)];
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
    if (c.kind != CredentialKind.password && c.kind != CredentialKind.totp) {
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

class BankCardEntry extends VaultEntry {
  final String? cardNumber;
  final String? cardHolderName;
  final int? expiryMonth;
  final int? expiryYear;
  final String? cvv;
  final String? bankName;
  final CardType? cardType;

  BankCardEntry.base(
    super.b, {
    this.cardNumber,
    this.cardHolderName,
    this.expiryMonth,
    this.expiryYear,
    this.cvv,
    this.bankName,
    this.cardType,
  }) : super.base();

  const BankCardEntry({
    required super.id,
    required super.title,
    required super.createdAt,
    required super.updatedAt,
    super.type = EntryType.bankCard,
    super.customFields = const [],
    super.tags = const [],
    super.isFavorite = false,
    super.folderId,
    super.deletedAt,
    this.cardNumber,
    this.cardHolderName,
    this.expiryMonth,
    this.expiryYear,
    this.cvv,
    this.bankName,
    this.cardType,
  });

  factory BankCardEntry.fromJson(Map<String, dynamic> json) {
    final b = VaultBaseData.fromJson(json);
    return BankCardEntry.base(
      b,
      cardNumber: json['cardNumber'] as String?,
      cardHolderName: json['cardHolderName'] as String?,
      expiryMonth: json['expiryMonth'] as int?,
      expiryYear: json['expiryYear'] as int?,
      cvv: json['cvv'] as String?,
      bankName: json['bankName'] as String?,
      cardType: json['cardType'] != null
          ? CardType.values.firstWhere(
              (e) => e.name == json['cardType'],
              orElse: () => CardType.other,
            )
          : null,
    );
  }

  @override
  BankCardEntry copyWith({
    String? title,
    DateTime? updatedAt,
    List<CustomField>? customFields,
    List<String>? tags,
    bool? isFavorite,
    String? folderId,
    bool clearFolderId = false,
    String? cardNumber,
    String? cardHolderName,
    int? expiryMonth,
    int? expiryYear,
    String? cvv,
    String? bankName,
    CardType? cardType,
    bool clearCardNumber = false,
    bool clearCvv = false,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) => BankCardEntry(
    id: id,
    title: title ?? this.title,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    type: type,
    customFields: customFields ?? this.customFields,
    tags: tags ?? this.tags,
    isFavorite: isFavorite ?? this.isFavorite,
    folderId: clearFolderId ? null : (folderId ?? this.folderId),
    deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    cardNumber: clearCardNumber ? null : (cardNumber ?? this.cardNumber),
    cardHolderName: cardHolderName ?? this.cardHolderName,
    expiryMonth: expiryMonth ?? this.expiryMonth,
    expiryYear: expiryYear ?? this.expiryYear,
    cvv: clearCvv ? null : (cvv ?? this.cvv),
    bankName: bankName ?? this.bankName,
    cardType: cardType ?? this.cardType,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'cardNumber': cardNumber,
    'cardHolderName': cardHolderName,
    'expiryMonth': expiryMonth,
    'expiryYear': expiryYear,
    'cvv': cvv,
    'bankName': bankName,
    'cardType': cardType?.name,
  };

  bool _fieldsEqual(BankCardEntry other) =>
      other.cardNumber == cardNumber &&
      other.cardHolderName == cardHolderName &&
      other.expiryMonth == expiryMonth &&
      other.expiryYear == expiryYear &&
      other.cvv == cvv &&
      other.bankName == bankName &&
      other.cardType == cardType;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BankCardEntry && super == other && _fieldsEqual(other);

  @override
  int get hashCode => Object.hash(
    super.hashCode,
    cardNumber,
    cardHolderName,
    expiryMonth,
    expiryYear,
    cvv,
    bankName,
    cardType,
  );
}

class SecureNoteEntry extends VaultEntry {
  final String? content;
  final bool isMarkdown;

  SecureNoteEntry.base(super.b, {this.content, this.isMarkdown = false})
    : super.base();

  const SecureNoteEntry({
    required super.id,
    required super.title,
    required super.createdAt,
    required super.updatedAt,
    super.type = EntryType.secureNote,
    super.customFields = const [],
    super.tags = const [],
    super.isFavorite = false,
    super.folderId,
    super.deletedAt,
    this.content,
    this.isMarkdown = false,
  });

  factory SecureNoteEntry.fromJson(Map<String, dynamic> json) {
    final b = VaultBaseData.fromJson(json);
    return SecureNoteEntry.base(
      b,
      content: json['content'] as String?,
      isMarkdown: json['isMarkdown'] as bool? ?? false,
    );
  }

  @override
  SecureNoteEntry copyWith({
    String? title,
    DateTime? updatedAt,
    List<CustomField>? customFields,
    List<String>? tags,
    bool? isFavorite,
    String? folderId,
    bool clearFolderId = false,
    String? content,
    bool? isMarkdown,
    bool clearContent = false,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) => SecureNoteEntry(
    id: id,
    title: title ?? this.title,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    type: type,
    customFields: customFields ?? this.customFields,
    tags: tags ?? this.tags,
    isFavorite: isFavorite ?? this.isFavorite,
    folderId: clearFolderId ? null : (folderId ?? this.folderId),
    deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    content: clearContent ? null : (content ?? this.content),
    isMarkdown: isMarkdown ?? this.isMarkdown,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'content': content,
    'isMarkdown': isMarkdown,
  };

  bool _fieldsEqual(SecureNoteEntry other) =>
      other.content == content && other.isMarkdown == isMarkdown;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SecureNoteEntry && super == other && _fieldsEqual(other);

  @override
  int get hashCode => Object.hash(super.hashCode, content, isMarkdown);
}

class IdentityEntry extends VaultEntry {
  final String? firstName;
  final String? lastName;
  final String? middleName;
  final DateTime? birthDate;
  final String? idNumber;
  final String? address;
  final String? phone;
  final String? email;

  IdentityEntry.base(
    super.b, {
    this.firstName,
    this.lastName,
    this.middleName,
    this.birthDate,
    this.idNumber,
    this.address,
    this.phone,
    this.email,
  }) : super.base();

  const IdentityEntry({
    required super.id,
    required super.title,
    required super.createdAt,
    required super.updatedAt,
    super.type = EntryType.identity,
    super.customFields = const [],
    super.tags = const [],
    super.isFavorite = false,
    super.folderId,
    super.deletedAt,
    this.firstName,
    this.lastName,
    this.middleName,
    this.birthDate,
    this.idNumber,
    this.address,
    this.phone,
    this.email,
  });

  factory IdentityEntry.fromJson(Map<String, dynamic> json) {
    final b = VaultBaseData.fromJson(json);
    return IdentityEntry.base(
      b,
      firstName: json['firstName'] as String?,
      lastName: json['lastName'] as String?,
      middleName: json['middleName'] as String?,
      birthDate: json['birthDate'] != null
          ? DateTime.parse(json['birthDate'] as String)
          : null,
      idNumber: json['idNumber'] as String?,
      address: json['address'] as String?,
      phone: json['phone'] as String?,
      email: json['email'] as String?,
    );
  }

  @override
  IdentityEntry copyWith({
    String? title,
    DateTime? updatedAt,
    List<CustomField>? customFields,
    List<String>? tags,
    bool? isFavorite,
    String? folderId,
    bool clearFolderId = false,
    String? firstName,
    String? lastName,
    String? middleName,
    DateTime? birthDate,
    String? idNumber,
    String? address,
    String? phone,
    String? email,
    bool clearIdNumber = false,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
  }) => IdentityEntry(
    id: id,
    title: title ?? this.title,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    type: type,
    customFields: customFields ?? this.customFields,
    tags: tags ?? this.tags,
    isFavorite: isFavorite ?? this.isFavorite,
    folderId: clearFolderId ? null : (folderId ?? this.folderId),
    deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
    firstName: firstName ?? this.firstName,
    lastName: lastName ?? this.lastName,
    middleName: middleName ?? this.middleName,
    birthDate: birthDate ?? this.birthDate,
    idNumber: clearIdNumber ? null : (idNumber ?? this.idNumber),
    address: address ?? this.address,
    phone: phone ?? this.phone,
    email: email ?? this.email,
  );

  @override
  Map<String, dynamic> toJson() => {
    ...super.toJson(),
    'firstName': firstName,
    'lastName': lastName,
    'middleName': middleName,
    'birthDate': birthDate?.toIso8601String(),
    'idNumber': idNumber,
    'address': address,
    'phone': phone,
    'email': email,
  };

  bool _fieldsEqual(IdentityEntry other) =>
      other.firstName == firstName &&
      other.lastName == lastName &&
      other.middleName == middleName &&
      other.birthDate == birthDate &&
      other.idNumber == idNumber &&
      other.address == address &&
      other.phone == phone &&
      other.email == email;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IdentityEntry && super == other && _fieldsEqual(other);

  @override
  int get hashCode => Object.hash(
    super.hashCode,
    firstName,
    lastName,
    middleName,
    birthDate,
    idNumber,
    address,
    phone,
    email,
  );
}
