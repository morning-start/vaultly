import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vaultly_core/vaultly_core.dart';
import '../data/vault_service.dart';

/// 保险库状态
///
/// 两个列表必须分清（ADR-006 R3）：
/// - [entries] 活跃条目，**不含**回收站里的墓碑 —— 界面展示用；
/// - [allEntries] 全部条目，**含**墓碑 —— 持久化、合并、上传用。
///
/// 同步误用 [entries] 会让删除无法传播到其他设备（条目在别处复活）。
class VaultState {
  /// 是否已完成首次加载
  final bool isLoaded;

  /// 条目变更序号：每次写操作递增，派生 Provider 依赖它做缓存失效
  final int revision;

  /// 活跃条目只读快照（不含墓碑）
  final List<VaultEntry> entries;

  /// 全部条目只读快照（含墓碑，供同步/合并使用）
  final List<VaultEntry> allEntries;

  /// 最近一次操作错误（展示后清除）
  final String? error;

  /// 本次加载是否从写前备份恢复（主数据损坏）
  final bool recoveredFromBackup;

  /// 本次加载是否因为「DEK 已落盘但数据没迁移完」而回退到旧密钥体系
  final bool recoveredFromStaleDek;

  const VaultState({
    this.isLoaded = false,
    this.revision = 0,
    this.entries = const [],
    this.allEntries = const [],
    this.error,
    this.recoveredFromBackup = false,
    this.recoveredFromStaleDek = false,
  });

  /// 回收站内容（墓碑，按删除时间倒序）
  List<VaultEntry> get trashedEntries {
    final trashed = allEntries.where((e) => e.isDeleted).toList()
      ..sort((a, b) => b.deletedAt!.compareTo(a.deletedAt!));
    return trashed;
  }

  /// 回收站条目数（设置页入口角标用）
  int get trashCount => allEntries.where((e) => e.isDeleted).length;

  VaultState copyWith({
    bool? isLoaded,
    int? revision,
    List<VaultEntry>? entries,
    List<VaultEntry>? allEntries,
    String? error,
    bool? recoveredFromBackup,
    bool? recoveredFromStaleDek,
    bool clearError = false,
  }) => VaultState(
    isLoaded: isLoaded ?? this.isLoaded,
    revision: revision ?? this.revision,
    entries: entries ?? this.entries,
    allEntries: allEntries ?? this.allEntries,
    error: clearError ? null : (error ?? this.error),
    recoveredFromBackup: recoveredFromBackup ?? this.recoveredFromBackup,
    recoveredFromStaleDek: recoveredFromStaleDek ?? this.recoveredFromStaleDek,
  );
}

/// 保险库状态管理器
///
/// 应用内唯一的条目数据源：
/// - 解锁后调用 [unlock] 注入密钥并加载；
/// - 所有写操作经过此处，成功后同步刷新内存态并递增 revision，
///   下游 Provider 自动失效重建，无需手动通知。
class VaultNotifier extends StateNotifier<VaultState> {
  final VaultService _service;

  /// 解密失败时的回退密钥提供方（旧密钥体系：masterSecret）
  ///
  /// ADR-006 R2 的迁移若在「DEK 已落盘、数据未重加密」之间被打断，
  /// 下次解锁会拿 DEK 去解 masterSecret 密文，表现为「保险库解密失败」。
  /// 拿到回退密钥就能把数据读回来，而不是把用户锁在门外。
  final Uint8List? Function()? fallbackKeyProvider;

  /// 回退成功后的善后（丢弃那个没派上用场的 DEK，让下次解锁重走迁移）
  final Future<void> Function()? onFallbackSucceeded;

  VaultNotifier(
    this._service, {
    this.fallbackKeyProvider,
    this.onFallbackSucceeded,
  }) : super(const VaultState());

  /// 是否已完成首次加载（供外部决定 unlock vs rotateKey）
  bool get isLoaded => state.isLoaded;

  /// 上一次加载是否失败（失败时禁止按「已加载」处理，否则会把空列表写盘）
  bool get hasLoadError => state.error != null;

  int get _nextRevision => state.revision + 1;

  /// 解锁/密钥变更时加载保险库。
  ///
  /// 幂等：重复以相同密钥调用不会重复加载。
  Future<void> unlock(Uint8List encryptionKey) async {
    _service.setEncryptionKey(encryptionKey);
    await _reload();
  }

  /// 密钥轮换：用新密钥重加密并持久化全部数据。
  ///
  /// 用于「本地数据从 masterSecret 迁移到 DEK」（ADR-006 R2）。
  /// 改主密码本身不再需要它——那只重新包装 DEK，数据不动。
  Future<void> rotateKey(Uint8List newKey) async {
    await _service.rekeyTo(newKey);
    state = state.copyWith(revision: _nextRevision);
  }

  Future<void> _reload() async {
    try {
      await _service.loadVault();
      state = state.copyWith(
        isLoaded: true,
        revision: _nextRevision,
        entries: _service.activeEntries,
        allEntries: _service.entries,
        recoveredFromBackup: _service.recoveredFromPrevious,
        error: null,
      );
    } on AppException catch (e) {
      if (await _retryWithFallbackKey(e)) return;
      state = state.copyWith(isLoaded: true, error: e.message);
    } on Exception catch (e) {
      state = state.copyWith(isLoaded: true, error: e.toString());
    }
  }

  /// 解密失败时，用旧密钥体系（masterSecret）再读一次。
  ///
  /// 只在「当前会话密钥 ≠ 回退密钥」且错误码是 VAULT_DECRYPT_FAILED 时尝试；
  /// 成功则说明数据仍由旧密钥加密（迁移被打断），此时丢弃那个没派上用场的
  /// DEK 并保留回退密钥，下次解锁会重新走一遍完整迁移。
  ///
  /// 失败则原样返回 false，由调用方抛原错误——绝不因为「试过」就假装成功。
  Future<bool> _retryWithFallbackKey(AppException cause) async {
    final provider = fallbackKeyProvider;
    if (provider == null) return false;
    if (cause is! VaultException ||
        cause.code != VaultException.codeDecryptFailed) {
      return false;
    }

    final fallback = provider();
    if (fallback == null) return false;

    try {
      _service.setEncryptionKey(fallback);
      await _service.loadVault();
    } catch (e) {
      debugPrint('VaultNotifier: 回退旧密钥仍失败，保留原错误: $e');
      return false;
    }

    debugPrint('VaultNotifier: 数据仍是旧密钥加密（迁移被打断），已回退并准备重建 DEK');
    try {
      await onFallbackSucceeded?.call();
    } catch (e) {
      debugPrint('VaultNotifier: 回退善后失败（不影响本次数据可读）: $e');
    }

    state = state.copyWith(
      isLoaded: true,
      revision: _nextRevision,
      entries: _service.activeEntries,
      allEntries: _service.entries,
      recoveredFromBackup: _service.recoveredFromPrevious,
      recoveredFromStaleDek: true,
      error: null,
    );
    return true;
  }

  /// 写操作的统一包装：执行 → 失败回滚内存态 → 成功刷新快照。
  Future<bool> _mutate(Future<void> Function() action) async {
    // 快照必须是「含墓碑的全量」，否则回滚会把回收站里的条目丢掉
    final snapshot = _service.entries;
    try {
      await action();
      state = state.copyWith(
        revision: _nextRevision,
        entries: _service.activeEntries,
        allEntries: _service.entries,
        clearError: true,
      );
      return true;
    } on AppException catch (e) {
      await _rollback(snapshot);
      state = state.copyWith(error: e.message);
      return false;
    } on Exception catch (e) {
      await _rollback(snapshot);
      state = state.copyWith(error: e.toString());
      return false;
    }
  }

  /// 持久化失败时回滚服务层内存态，避免内存与磁盘不一致。
  Future<void> _rollback(List<VaultEntry> snapshot) async {
    try {
      await _service.replaceAllEntries(snapshot);
    } on Exception {
      // 回滚失败（如密钥已失效）：保持现状，下次加载时从磁盘恢复
    }
  }

  /// 手动重载（错误恢复/外部恢复后调用）。
  Future<void> reload() => _reload();

  /// 锁定：密钥被回收时清空内存态条目，敏感数据不驻留内存。
  void lock() {
    state = const VaultState();
  }

  Future<bool> addEntry(VaultEntry entry) =>
      _mutate(() => _service.addEntry(entry));

  Future<bool> updateEntry(VaultEntry entry) =>
      _mutate(() => _service.updateEntry(entry));

  Future<bool> deleteEntry(String id) =>
      _mutate(() => _service.deleteEntry(id));

  /// 从回收站恢复条目
  Future<bool> restoreEntry(String id) =>
      _mutate(() => _service.restoreEntry(id));

  /// 彻底删除单个条目（不可恢复）
  Future<bool> purgeEntry(String id) => _mutate(() => _service.purgeEntry(id));

  /// 清空回收站
  Future<bool> purgeAllTrashed() => _mutate(() => _service.purgeAllTrashed());

  /// 物理清除已超过保留期的墓碑
  Future<bool> purgeExpiredTombstones() =>
      _mutate(() => _service.purgeExpiredTombstones());

  Future<bool> replaceAllEntries(List<VaultEntry> entries) =>
      _mutate(() => _service.replaceAllEntries(entries));

  Future<bool> toggleFavorite(String entryId) =>
      _mutate(() => _service.toggleFavorite(entryId));

  /// 清除错误提示
  void clearError() {
    if (state.error != null) {
      state = state.copyWith(clearError: true);
    }
  }
}
