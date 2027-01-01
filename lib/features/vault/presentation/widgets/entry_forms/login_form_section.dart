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
        .where((d) => d.kind == CredentialKind.password && d.archivedAt != null)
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
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: colorScheme.error,
                ),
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
