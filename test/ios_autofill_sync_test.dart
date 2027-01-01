import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/autofill/data/ios_autofill_platform.dart';
import 'package:vaultly/features/autofill/domain/ios_autofill_sync.dart';
import 'package:vaultly_core/vaultly_core.dart';

class _FakePlatform implements IosAutofillPlatform {
  final List<String> calls = [];
  String? keyBase64;
  bool identityStoreEnabled = true;
  String? lastIndexJson;
  String? lastPayloadJson;

  @override
  Future<String?> getOrCreateKey() async {
    calls.add('getOrCreateKey');
    return keyBase64;
  }

  @override
  Future<bool> applySnapshot({
    required String indexJson,
    required String payloadJson,
  }) async {
    calls.add('applySnapshot');
    lastIndexJson = indexJson;
    lastPayloadJson = payloadJson;
    return identityStoreEnabled;
  }

  @override
  Future<void> clearPayload() async {
    calls.add('clearPayload');
  }

  @override
  Future<void> clearAll() async {
    calls.add('clearAll');
  }
}

void main() {
  final t0 = DateTime(2026, 1, 1);
  final validKey = base64Encode(List<int>.generate(32, (i) => i + 1));

  LoginEntry login({String password = 'P@ss!'}) => LoginEntry(
    id: 'acc-1',
    title: 'GitHub',
    createdAt: t0,
    updatedAt: t0,
    username: 'alice',
    url: 'https://github.com',
    credentials: [
      AccountCredential(
        id: 'p1',
        kind: CredentialKind.password,
        label: '当前密码',
        secret: password,
        isPrimary: true,
        createdAt: t0,
        updatedAt: t0,
      ),
    ],
  );

  test('未开启自动填充时清空系统索引与文件', () async {
    final platform = _FakePlatform()..keyBase64 = validKey;
    final sync = IosAutofillSync(platform);

    await sync.requestSync(
      enabled: false,
      vaultUnlocked: true,
      entries: [login()],
    );

    expect(platform.calls, ['clearAll']);
    expect(platform.lastIndexJson, isNull);
  });

  test('开启但保险库锁定时只清除加密负载', () async {
    final platform = _FakePlatform()..keyBase64 = validKey;
    final sync = IosAutofillSync(platform);

    await sync.requestSync(
      enabled: true,
      vaultUnlocked: false,
      entries: const [],
    );

    expect(platform.calls, ['clearPayload']);
    expect(platform.lastIndexJson, isNull);
  });

  test('开启且解锁时写入加密快照与元数据索引', () async {
    final platform = _FakePlatform()..keyBase64 = validKey;
    final sync = IosAutofillSync(platform);

    await sync.requestSync(
      enabled: true,
      vaultUnlocked: true,
      entries: [login()],
    );

    expect(platform.calls, ['getOrCreateKey', 'applySnapshot']);
    final index = jsonDecode(platform.lastIndexJson!) as Map<String, dynamic>;
    expect((index['entries'] as List).single['domain'], 'github.com');
    expect(platform.lastPayloadJson, contains('"ciphertext"'));
    expect(platform.lastPayloadJson, isNot(contains('P@ss!')));
  });

  test('密钥缺失或长度非法时记录错误且不写入快照', () async {
    final missingKey = _FakePlatform();
    final sync = IosAutofillSync(missingKey);
    await sync.requestSync(
      enabled: true,
      vaultUnlocked: true,
      entries: [login()],
    );
    expect(missingKey.calls, ['getOrCreateKey']);
    expect(missingKey.lastIndexJson, isNull);

    final shortKey = _FakePlatform()
      ..keyBase64 = base64Encode(List<int>.filled(16, 7));
    final sync2 = IosAutofillSync(shortKey);
    await sync2.requestSync(
      enabled: true,
      vaultUnlocked: true,
      entries: [login()],
    );
    expect(shortKey.calls, ['getOrCreateKey']);
    expect(shortKey.lastIndexJson, isNull);
  });

  test('连续同步按顺序串行执行', () async {
    final platform = _FakePlatform()..keyBase64 = validKey;
    final sync = IosAutofillSync(platform);

    final first = sync.requestSync(
      enabled: true,
      vaultUnlocked: true,
      entries: [login(password: 'first')],
    );
    final second = sync.requestSync(
      enabled: true,
      vaultUnlocked: false,
      entries: const [],
    );
    await Future.wait([first, second]);

    expect(platform.calls, ['getOrCreateKey', 'applySnapshot', 'clearPayload']);
  });
}
