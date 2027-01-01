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
  }
}
