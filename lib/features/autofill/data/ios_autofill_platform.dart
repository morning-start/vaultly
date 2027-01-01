import 'package:flutter/services.dart';

/// iOS 自动填充原生能力端口。
///
/// 隔离 Dart 业务与 `MethodChannel` / iOS App Group / Keychain /
/// `ASCredentialIdentityStore` 细节，便于测试替换实现。
abstract class IosAutofillPlatform {
  /// 读取或创建共享 Keychain 中的 AES-256 负载密钥，返回 base64。
  Future<String?> getOrCreateKey();

  /// 将快照写入 App Group 并同步系统凭据身份库。
  ///
  /// 返回系统自动填充是否已启用（用于提示用户去系统设置开启）。
  Future<bool> applySnapshot({
    required String indexJson,
    required String payloadJson,
  });

  /// 仅删除加密密码负载（保险库锁定态，不暴露秘密，保留元数据索引）。
  Future<void> clearPayload();

  /// 删除共享文件、负载密钥并清空系统凭据身份库（关闭自动填充）。
  Future<void> clearAll();
}

/// 基于 `com.vaultly/ios_autofill` 通道的原生实现。
class MethodChannelIosAutofillPlatform implements IosAutofillPlatform {
  const MethodChannelIosAutofillPlatform();

  static const MethodChannel _channel = MethodChannel(
    'com.vaultly/ios_autofill',
  );

  @override
  Future<String?> getOrCreateKey() {
    return _channel.invokeMethod<String>('getOrCreateKey');
  }

  @override
  Future<bool> applySnapshot({
    required String indexJson,
    required String payloadJson,
  }) async {
    final result = await _channel.invokeMethod<bool>('applyAutofillSnapshot', {
      'indexJson': indexJson,
      'payloadJson': payloadJson,
    });
    return result ?? false;
  }

  @override
  Future<void> clearPayload() {
    return _channel.invokeMethod<void>('clearPayload');
  }

  @override
  Future<void> clearAll() {
    return _channel.invokeMethod<void>('clearAutofill');
  }
}
