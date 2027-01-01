import 'dart:typed_data';
import 'package:crypto/crypto.dart';

class TOTPService {
  static const int _defaultDigits = 6;
  static const int _defaultPeriod = 30;

  String generateTOTP(
    String secret, {
    int digits = _defaultDigits,
    int period = _defaultPeriod,
    Algorithm algorithm = Algorithm.sha1,
  }) {
    final counter = _getTimeCounter(period);
    return _generateHOTP(secret, counter, digits, algorithm);
  }

  bool validateTOTP(
    String code,
    String secret, {
    int window = 1,
    int digits = _defaultDigits,
    int period = _defaultPeriod,
    Algorithm algorithm = Algorithm.sha1,
  }) {
    if (code.length != digits) return false;

    final counter = _getTimeCounter(period);

    for (int i = -window; i <= window; i++) {
      final expectedCode = _generateHOTP(
        secret,
        counter + i,
        digits,
        algorithm,
      );
      if (expectedCode == code) {
        return true;
      }
    }

    return false;
  }

  /// 解析 otpauth:// 二维码内容
  ///
  /// 兼容真实世界里的几种写法：
  /// - `otpauth://totp/Issuer:account?secret=...&issuer=Issuer`（issuer 重复出现在 query 与 label）
  /// - label 里带 URL 编码（空格、`:`、`@` 等）
  /// - 只给 account、不给 issuer
  /// 只接受 TOTP；HOTP 与普通网址一律返回 null，交给调用方提示。
  TOTPConfig? parseOTPAuthURI(String uri) {
    try {
      final parsedUri = Uri.tryParse(uri);
      if (parsedUri == null ||
          parsedUri.scheme.toLowerCase() != 'otpauth' ||
          parsedUri.host.toLowerCase() != 'totp') {
        return null;
      }

      final query = parsedUri.queryParameters;
      final secret = query['secret'];
      if (secret == null || secret.isEmpty) return null;

      // label 段：先去掉前导 '/'，再做 URL 解码
      var label = parsedUri.path;
      if (label.startsWith('/')) label = label.substring(1);
      label = Uri.decodeComponent(label).trim();

      var issuer = (query['issuer'] ?? '').trim();
      var accountName = label;

      // label 形如「Issuer:account」时拆开；query 里已有 issuer 则以 query 为准
      final separator = label.indexOf(':');
      if (separator >= 0) {
        final labelIssuer = label.substring(0, separator).trim();
        accountName = label.substring(separator + 1).trim();
        if (issuer.isEmpty) issuer = labelIssuer;
      }

      final digits = int.tryParse(query['digits'] ?? '') ?? _defaultDigits;
      final period = int.tryParse(query['period'] ?? '') ?? _defaultPeriod;
      final algorithm = totpAlgorithmFromName(query['algorithm']);

      return TOTPConfig(
        secret: secret.toUpperCase(),
        issuer: issuer,
        accountName: accountName,
        digits: digits,
        period: period,
        algorithm: algorithm,
      );
    } catch (_) {
      return null;
    }
  }

  String generateOTPAuthURI(TOTPConfig config) {
    final params = <String, String>{
      'secret': config.secret,
      'issuer': config.issuer,
      'digits': config.digits.toString(),
      'period': config.period.toString(),
      'algorithm': _algorithmToString(config.algorithm),
    };

    return Uri(
      scheme: 'otpauth',
      host: 'totp',
      path: '/${config.issuer}:${config.accountName}',
      queryParameters: params,
    ).toString();
  }

  int getRemainingSeconds({int period = _defaultPeriod}) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return period - (now % period);
  }

  int _getTimeCounter(int period) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return now ~/ period;
  }

  String _generateHOTP(
    String secret,
    int counter,
    int digits,
    Algorithm algorithm,
  ) {
    final key = _base32Decode(secret);
    final counterBytes = _intToBytes(counter);

    final Hmac hmac = Hmac(switch (algorithm) {
      Algorithm.sha1 => sha1,
      Algorithm.sha256 => sha256,
      Algorithm.sha512 => sha512,
    }, key);
    final digest = hmac.convert(counterBytes);
    final hash = digest.bytes;

    final offset = hash[hash.length - 1] & 0x0F;
    final binary =
        ((hash[offset] & 0x7F) << 24) |
        ((hash[offset + 1] & 0xFF) << 16) |
        ((hash[offset + 2] & 0xFF) << 8) |
        (hash[offset + 3] & 0xFF);

    final otp = binary % _pow10(digits);
    return otp.toString().padLeft(digits, '0');
  }

  Uint8List _intToBytes(int value) {
    final bytes = Uint8List(8);
    for (int i = 7; i >= 0; i--) {
      bytes[i] = value & 0xFF;
      value >>= 8;
    }
    return bytes;
  }

  Uint8List _base32Decode(String input) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final cleanInput = input
        .toUpperCase()
        .replaceAll('=', '')
        .replaceAll(' ', '');

    final output = <int>[];
    var buffer = 0;
    var bitsLeft = 0;

    for (int i = 0; i < cleanInput.length; i++) {
      final char = cleanInput[i];
      final value = alphabet.indexOf(char);
      if (value < 0) continue;

      buffer = (buffer << 5) | value;
      bitsLeft += 5;

      if (bitsLeft >= 8) {
        output.add((buffer >> (bitsLeft - 8)) & 0xFF);
        bitsLeft -= 8;
      }
    }

    return Uint8List.fromList(output);
  }

  int _pow10(int n) {
    int result = 1;
    for (int i = 0; i < n; i++) {
      result *= 10;
    }
    return result;
  }

  String _algorithmToString(Algorithm algo) {
    switch (algo) {
      case Algorithm.sha1:
        return 'SHA1';
      case Algorithm.sha256:
        return 'SHA256';
      case Algorithm.sha512:
        return 'SHA512';
    }
  }
}

/// 把算法名字（如 `SHA256`，大小写不敏感）映射到 [Algorithm]。
///
/// 未知或空值一律回退到 SHA1，与 otpauth:// 的默认约定一致。
Algorithm totpAlgorithmFromName(String? name) {
  switch (name?.toUpperCase()) {
    case 'SHA256':
      return Algorithm.sha256;
    case 'SHA512':
      return Algorithm.sha512;
    default:
      return Algorithm.sha1;
  }
}

class TOTPConfig {
  final String secret;
  final String issuer;
  final String accountName;
  final int digits;
  final int period;
  final Algorithm algorithm;

  TOTPConfig({
    required this.secret,
    required this.issuer,
    required this.accountName,
    this.digits = 6,
    this.period = 30,
    this.algorithm = Algorithm.sha1,
  });
}

enum Algorithm { sha1, sha256, sha512 }
