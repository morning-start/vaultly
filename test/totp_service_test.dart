import 'package:flutter_test/flutter_test.dart';
import 'package:vaultly/features/tools/totp_service.dart';

void main() {
  final service = TOTPService();
  const secret = 'JBSWY3DPEHPK3PXP';

  test('支持 digits=8 的生成与校验', () {
    final code = service.generateTOTP(secret, digits: 8);
    expect(code.length, 8);
    expect(service.validateTOTP(code, secret, digits: 8), isTrue);
  });

  test('algorithm 不同则校验不通过', () {
    final sha256Code = service.generateTOTP(
      secret,
      algorithm: Algorithm.sha256,
    );
    expect(service.validateTOTP(sha256Code, secret), isFalse);
    expect(
      service.validateTOTP(sha256Code, secret, algorithm: Algorithm.sha256),
      isTrue,
    );
  });

  test('totpAlgorithmFromName 映射大小写', () {
    expect(totpAlgorithmFromName('SHA256'), Algorithm.sha256);
    expect(totpAlgorithmFromName('sha512'), Algorithm.sha512);
    expect(totpAlgorithmFromName(null), Algorithm.sha1);
  });
}
