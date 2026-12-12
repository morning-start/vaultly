import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/tools/totp_service.dart';

// 扫码链路的地基：otpauth:// 解析必须稳。
// 扫到什么都能解析成 TOTP 之前，界面上的「扫码添加 TOTP」就是空按钮。
void main() {
  final service = TOTPService();

  group('otpauth 二维码解析', () {
    test('标准 otpauth URI：带 issuer / digits / period / algorithm', () {
      final config = service.parseOTPAuthURI(
        'otpauth://totp/GitHub:octocat'
        '?secret=jbswy3dpehpk3pxp'
        '&issuer=GitHub&algorithm=SHA256&digits=8&period=60',
      );

      expect(config, isNotNull);
      expect(config!.issuer, 'GitHub');
      expect(config.accountName, 'octocat');
      expect(config.secret, 'JBSWY3DPEHPK3PXP');
      expect(config.digits, 8);
      expect(config.period, 60);
      expect(config.algorithm, Algorithm.sha256);
    });

    test('URL 编码的 issuer 应正确解码', () {
      final config = service.parseOTPAuthURI(
        'otpauth://totp/ACME%20Co%3Aalice%40acme.com'
        '?secret=JBSWY3DPEHPK3PXP&issuer=ACME%20Co',
      );

      expect(config, isNotNull);
      expect(config!.issuer, 'ACME Co');
      expect(config.accountName, 'alice@acme.com');
    });

    test('缺少 secret 的二维码不算 TOTP', () {
      expect(service.parseOTPAuthURI('otpauth://totp/GitHub:octocat'), isNull);
    });

    test('非 otpauth 的二维码（网址/普通文本）应被拒绝', () {
      expect(service.parseOTPAuthURI('https://github.com'), isNull);
      expect(service.parseOTPAuthURI('just some text'), isNull);
      expect(service.parseOTPAuthURI(''), isNull);
    });

    test('解析出的密钥能直接生成 6 位验证码', () {
      final config = service.parseOTPAuthURI(
        'otpauth://totp/GitHub:octocat?secret=JBSWY3DPEHPK3PXP&issuer=GitHub',
      );

      final code = service.generateTOTP(
        config!.secret,
        digits: config.digits,
        period: config.period,
      );
      expect(code.length, 6);
      expect(int.tryParse(code), isNotNull);
    });
  });
}
