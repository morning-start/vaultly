import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:vaultly_core/vaultly_core.dart';
import 'vault_providers.dart';
import '../../../shared/widgets/section_card.dart';
import '../../../shared/widgets/loading_button.dart';
import '../../../features/tools/password_generator.dart';
import '../../../features/tools/totp_service.dart';
import '../../../shared/widgets/app_toast.dart';
import 'widgets/type_picker.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/theme/vaultly_colors.dart';
import 'widgets/entry_forms/credential_draft.dart';
import 'widgets/entry_forms/entry_form_controllers.dart';
import 'widgets/entry_forms/login_form_section.dart';
import 'widgets/entry_forms/bank_card_form_section.dart';
import 'widgets/entry_forms/secure_note_form_section.dart';
import 'widgets/entry_forms/identity_form_section.dart';

/// 添加/编辑条目页（原型 add-entry.html）
///
/// 页面负责：类型选择、通用字段（标题/标签）、分区组装与保存流程；
/// 各条目类型的专属字段渲染在 widgets/entry_forms/ 下的对应分区组件中，
/// 表单控制器统一由 [EntryFormControllers] 管理生命周期。
///
/// 结构：52 顶栏（取消 / 标题 / 保存）→ 四列类型网格 → 基本信息 / 整理 /
/// 类型字段分区 → 底部固定保存按钮。
class AddEntryPage extends ConsumerStatefulWidget {
  final String? entryId;
  final EntryType? initialEntryType;

  /// 扫码页回传的 TOTP 配置（otpauth），进入表单即预填，免去手抄密钥
  final TOTPConfig? scannedTotp;

  const AddEntryPage({
    super.key,
    this.entryId,
    this.initialEntryType,
    this.scannedTotp,
  });

  @override
  ConsumerState<AddEntryPage> createState() => _AddEntryPageState();
}

class _AddEntryPageState extends ConsumerState<AddEntryPage> {
  final _formKey = GlobalKey<FormState>();
  late EntryType _selectedType;
  bool _isEditing = false;
  VaultEntry? _originalEntry;

  late final EntryFormControllers _c = EntryFormControllers();
  final BankCardFormState _bankCardState = BankCardFormState();
  final IdentityFormState _identityState = IdentityFormState();
  bool _isMarkdown = false;

  int _passwordStrength = 0;
  bool _isSaving = false;
  int _credentialSeq = 0;

  @override
  void initState() {
    super.initState();
    _selectedType = widget.initialEntryType ?? EntryType.login;

    _c.password.addListener(_updatePasswordStrength);

    if (widget.scannedTotp != null) {
      _applyScannedTotp(widget.scannedTotp!);
    }

    if (widget.entryId != null) {
      _isEditing = true;
      _loadEntry();
    }
  }

  /// 把扫码结果写进 TOTP 草稿与标题
  void _applyScannedTotp(TOTPConfig config) {
    final hasTotp = _c.credentials.any((d) => d.kind == CredentialKind.totp);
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

  /// 打开扫码页，识别成功即回填（失败/取消保持表单原样）
  Future<void> _scanTotpQrCode() async {
    final scanned = await context.push<TOTPConfig>('/scan-totp');
    if (scanned == null || !mounted) return;

    setState(() => _applyScannedTotp(scanned));
    final label = scanned.issuer.isNotEmpty
        ? scanned.issuer
        : scanned.accountName;
    AppToast.show(context, label.isEmpty ? '已填入 TOTP 密钥' : '已识别：$label');
  }

  @override
  void dispose() {
    _c.password.removeListener(_updatePasswordStrength);
    _c.dispose();
    super.dispose();
  }

  Future<void> _loadEntry() async {
    final entry = ref.read(vaultEntryByIdProvider(widget.entryId!));

    if (entry != null && mounted) {
      setState(() {
        _originalEntry = entry;
        _selectedType = entry.type;
        _c.loadFrom(entry);

        switch (entry.type) {
          case EntryType.bankCard:
            if (entry is BankCardEntry) {
              _bankCardState.expiryMonth = entry.expiryMonth;
              _bankCardState.expiryYear = entry.expiryYear;
              _bankCardState.cardType = entry.cardType ?? CardType.other;
            }
            break;
          case EntryType.secureNote:
            if (entry is SecureNoteEntry) {
              _isMarkdown = entry.isMarkdown;
            }
            break;
          case EntryType.identity:
            if (entry is IdentityEntry) {
              _identityState.birthDate = entry.birthDate;
            }
            break;
          case EntryType.login:
          case EntryType.custom:
            break;
        }
      });
    }
  }

  void _updatePasswordStrength() {
    setState(() {
      _passwordStrength = PasswordGenerator.calculateStrength(_c.password.text);
    });
  }

  /// 构建条目并写入保险库（由 _saveEntry 包裹，负责 loading 状态）。
  Future<void> _persistEntry() async {
    final vaultNotifier = ref.read(vaultNotifierProvider.notifier);

    final tags = _c.tags.text
        .split(',')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();

    final now = DateTime.now();
    final id = _isEditing && _originalEntry != null
        ? _originalEntry!.id
        : DateTime.now().millisecondsSinceEpoch.toString();
    final createdAt = _isEditing && _originalEntry != null
        ? _originalEntry!.createdAt
        : now;

    VaultEntry entry;

    switch (_selectedType) {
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
        entry = LoginEntry(
          id: id,
          title: _c.title.text,
          createdAt: createdAt,
          updatedAt: now,
          tags: tags,
          username: _c.username.text.isNotEmpty ? _c.username.text : null,
          email: _c.email.text.isNotEmpty ? _c.email.text : null,
          url: _c.url.text.isNotEmpty ? _c.url.text : null,
          notes: _c.notes.text.isNotEmpty ? _c.notes.text : null,
          credentials: credentials,
        );
        break;
      case EntryType.bankCard:
        entry = BankCardEntry(
          id: id,
          title: _c.title.text,
          createdAt: createdAt,
          updatedAt: now,
          tags: tags,
          cardNumber: _c.cardNumber.text.isNotEmpty ? _c.cardNumber.text : null,
          cardHolderName: _c.cardHolder.text.isNotEmpty
              ? _c.cardHolder.text
              : null,
          cvv: _c.cvv.text.isNotEmpty ? _c.cvv.text : null,
          bankName: _c.bankName.text.isNotEmpty ? _c.bankName.text : null,
          expiryMonth: _bankCardState.expiryMonth,
          expiryYear: _bankCardState.expiryYear,
          cardType: _bankCardState.cardType,
        );
        break;
      case EntryType.secureNote:
        entry = SecureNoteEntry(
          id: id,
          title: _c.title.text,
          createdAt: createdAt,
          updatedAt: now,
          tags: tags,
          content: _c.noteContent.text.isNotEmpty ? _c.noteContent.text : null,
          isMarkdown: _isMarkdown,
        );
        break;
      case EntryType.identity:
        entry = IdentityEntry(
          id: id,
          title: _c.title.text,
          createdAt: createdAt,
          updatedAt: now,
          tags: tags,
          firstName: _c.firstName.text.isNotEmpty ? _c.firstName.text : null,
          lastName: _c.lastName.text.isNotEmpty ? _c.lastName.text : null,
          middleName: _c.middleName.text.isNotEmpty ? _c.middleName.text : null,
          idNumber: _c.idNumber.text.isNotEmpty ? _c.idNumber.text : null,
          phone: _c.phone.text.isNotEmpty ? _c.phone.text : null,
          email: _c.email.text.isNotEmpty ? _c.email.text : null,
          address: _c.address.text.isNotEmpty ? _c.address.text : null,
          birthDate: _identityState.birthDate,
        );
        break;
      case EntryType.custom:
        entry = VaultEntry(
          id: id,
          title: _c.title.text,
          createdAt: createdAt,
          updatedAt: now,
          type: EntryType.custom,
          tags: tags,
        );
        break;
    }

    bool success;
    if (_isEditing) {
      success = await vaultNotifier.updateEntry(entry);
    } else {
      success = await vaultNotifier.addEntry(entry);
    }

    if (success && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_isEditing ? '条目更新成功' : '条目添加成功')));
      context.pop();
    } else if (!success && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '保存失败: ${ref.read(vaultNotifierProvider).error ?? '未知错误'}',
          ),
        ),
      );
    }
  }

  Future<void> _saveEntry() async {
    if (_isSaving) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);
    try {
      await _persistEntry();
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: colorScheme.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildNavBar(colorScheme, textTheme),
            Expanded(
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  children: [
                    if (!_isEditing) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 10),
                        child: Text(
                          '条目类型',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            letterSpacing: 0.2,
                            color: colorScheme.textMuted,
                          ),
                        ),
                      ),
                      EntryTypePicker(
                        value: _selectedType,
                        onChanged: (value) {
                          setState(() => _selectedType = value);
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                    SectionCard(
                      title: '基本信息',
                      children: [
                        TextFormField(
                          controller: _c.title,
                          decoration: const InputDecoration(
                            hintText: '例如：GitHub',
                            prefixIcon: Icon(Icons.title, size: 20),
                          ),
                          validator: (value) {
                            if (value == null || value.isEmpty) {
                              return '请输入标题';
                            }
                            return null;
                          },
                        ),
                      ],
                    ),
                    SectionCard(
                      title: '整理',
                      children: [
                        TextFormField(
                          controller: _c.tags,
                          decoration: const InputDecoration(
                            hintText: '用逗号分隔多个标签，例如：代码, 常用',
                            prefixIcon: Icon(Icons.tag, size: 20),
                          ),
                        ),
                      ],
                    ),
                    SectionCard(
                      title: _typeSectionTitle,
                      children: _buildTypeSpecificFields(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _buildActionBar(colorScheme),
    );
  }

  Widget _buildNavBar(ColorScheme colorScheme, TextTheme textTheme) {
    return SizedBox(
      width: double.infinity,
      height: AppTokens.navBarHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 8,
            child: TextButton(
              onPressed: _isSaving ? null : () => context.pop(),
              child: Text('取消', style: TextStyle(color: colorScheme.textMuted)),
            ),
          ),
          Text(_isEditing ? '编辑条目' : '添加条目', style: textTheme.titleMedium),
          Positioned(
            right: 8,
            child: TextButton(
              onPressed: _isSaving ? null : _saveEntry,
              child: const Text('保存'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionBar(ColorScheme colorScheme) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + bottomInset),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [colorScheme.bg, colorScheme.bg.withAlpha(0)],
        ),
      ),
      child: LoadingButton.filled(
        onPressed: _saveEntry,
        icon: Icons.save_outlined,
        label: _isEditing ? '保存修改' : '保存条目',
        isLoading: _isSaving,
      ),
    );
  }

  /// 当前类型的分区标题
  String get _typeSectionTitle => switch (_selectedType) {
    EntryType.login => '账号',
    EntryType.bankCard => '银行卡信息',
    EntryType.secureNote => '笔记内容',
    EntryType.identity => '身份信息',
    EntryType.custom => '自定义字段',
  };

  List<Widget> _buildTypeSpecificFields() {
    switch (_selectedType) {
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
      case EntryType.bankCard:
        return [BankCardFormSection(controllers: _c, state: _bankCardState)];
      case EntryType.secureNote:
        return [
          SecureNoteFormSection(
            controllers: _c,
            isMarkdown: _isMarkdown,
            onMarkdownChanged: (value) => setState(() => _isMarkdown = value),
          ),
        ];
      case EntryType.identity:
        return [IdentityFormSection(controllers: _c, state: _identityState)];
      case EntryType.custom:
        return const [];
    }
  }
}
