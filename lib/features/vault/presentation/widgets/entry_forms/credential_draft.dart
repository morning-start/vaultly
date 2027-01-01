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
    this.usedRecoveryCodes = const [],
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
  final List<String> usedRecoveryCodes;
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
        usedRecoveryCodes: c.usedRecoveryCodes,
        createdAt: c.createdAt,
      );

  AccountCredential toCredential({required DateTime now}) {
    final label = labelController.text.trim();
    final note = noteController.text.trim();
    final secret = secretController.text;
    final keptUsedCodes = kind != CredentialKind.recoveryCodes
        ? const <String>[]
        : usedRecoveryCodes.where((code) {
            final lines = secret
                .split(RegExp(r'\r?\n'))
                .map((line) => line.trim())
                .where((line) => line.isNotEmpty);
            return lines.contains(code);
          }).toList();
    return AccountCredential(
      id: id,
      kind: kind,
      label: label.isEmpty ? defaultCredentialLabel(kind) : label,
      secret: secret,
      isPrimary: isPrimary,
      archivedAt: archivedAt,
      note: note.isEmpty ? null : note,
      totpDigits: totpDigits,
      totpPeriod: totpPeriod,
      totpAlgorithm: totpAlgorithm,
      usedRecoveryCodes: keptUsedCodes,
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
