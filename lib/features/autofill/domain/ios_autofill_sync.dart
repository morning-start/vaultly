import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:vaultly_core/vaultly_core.dart';

import '../data/ios_autofill_platform.dart';
import 'autofill_snapshot.dart';

/// 把保险库状态同步为 iOS 自动填充快照。
///
/// 同步按队列串行执行，避免解锁、条目变更、设置开关几乎同时触发时
/// 旧快照覆盖新快照。所有异常只记录日志，不向 UI 抛出。
class IosAutofillSync {
  IosAutofillSync(this._platform);

  final IosAutofillPlatform _platform;
  Future<void> _tail = Future<void>.value();

  Future<void> requestSync({
    required bool enabled,
    required bool vaultUnlocked,
    required List<VaultEntry> entries,
  }) {
    final next = _tail.then(
      (_) => _perform(
        enabled: enabled,
        vaultUnlocked: vaultUnlocked,
        entries: entries,
      ),
    );
    _tail = next.catchError((Object error, StackTrace stackTrace) {
      debugPrint('iOS 自动填充同步失败: $error');
    });
    return _tail;
  }

  Future<void> _perform({
    required bool enabled,
    required bool vaultUnlocked,
    required List<VaultEntry> entries,
  }) async {
    if (!enabled) {
      await _platform.clearAll();
      return;
    }
    if (!vaultUnlocked) {
      await _platform.clearPayload();
      return;
    }

    final autofillEntries = buildAutofillEntries(entries);
    final keyBase64 = await _platform.getOrCreateKey();
    if (keyBase64 == null || keyBase64.isEmpty) {
      throw StateError('无法获取 iOS 自动填充密钥');
    }
    final Uint8List key;
    try {
      key = base64Decode(keyBase64);
    } catch (e) {
      throw StateError('iOS 自动填充密钥格式无效');
    }
    if (key.length != 32) {
      throw StateError('iOS 自动填充密钥长度异常: ${key.length}');
    }

    final snapshot = buildAutofillSnapshot(
      entries: autofillEntries,
      keyBytes: key,
    );
    await _platform.applySnapshot(
      indexJson: snapshot.indexJson,
      payloadJson: snapshot.payloadJson,
    );
  }
}
