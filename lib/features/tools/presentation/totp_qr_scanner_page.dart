import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../ui/theme/tokens.dart';
import '../totp_service.dart';

/// TOTP 二维码扫描页
///
/// 扫描 otpauth://totp/ 二维码，解析出 [TOTPConfig] 后通过 `context.push<TOTPConfig>()`
/// 的结果回传给调用方（工具页「扫码添加 TOTP」/ 登录表单的 TOTP 密钥扫码）。
///
/// 失败兜底：相机不可用、权限被拒、扫到的不是 TOTP 二维码时，
/// 明确给出原因并允许「手动填写」，不把用户卡死在扫码页。
class TotpQrScannerPage extends StatefulWidget {
  const TotpQrScannerPage({super.key});

  @override
  State<TotpQrScannerPage> createState() => _TotpQrScannerPageState();
}

class _TotpQrScannerPageState extends State<TotpQrScannerPage> {
  final TOTPService _totp = TOTPService();
  late final MobileScannerController _controller;

  bool _handled = false;
  bool _torchOn = false;
  String? _invalidMessage;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.noDuplicates,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleCapture(BarcodeCapture capture) async {
    if (_handled) return;

    String? raw;
    for (final barcode in capture.barcodes) {
      final value = barcode.rawValue?.trim();
      if (value != null && value.isNotEmpty) {
        raw = value;
        break;
      }
    }
    if (raw == null) return;
    final scannedValue = raw;

    final config = _totp.parseOTPAuthURI(scannedValue);
    if (config == null) {
      if (_invalidMessage != null) return;
      setState(() {
        _invalidMessage = scannedValue.startsWith('otpauth://')
            ? '暂不支持这种二维码（仅支持 otpauth://totp/）'
            : '这不是 TOTP 二维码，请对准验证器提供的二维码';
      });
      return;
    }

    _handled = true;
    await _controller.stop();
    if (!mounted) return;
    context.pop<TOTPConfig>(config);
  }

  Future<void> _toggleTorch() async {
    try {
      await _controller.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {
      // 无闪光灯的机型/平台直接忽略。
    }
  }

  void _close() => context.pop<TOTPConfig>(null);

  void _retry() {
    setState(() => _invalidMessage = null);
    _controller.start();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Positioned.fill(
            child: MobileScanner(
              controller: _controller,
              onDetect: _handleCapture,
              fit: BoxFit.cover,
              errorBuilder: (context, error) =>
                  _CameraUnavailable(onManualEntry: _close),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: const _ScanFramePainter()),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                _buildTopBar(context),
                const Spacer(),
                if (_invalidMessage != null)
                  _InvalidNotice(
                    message: _invalidMessage!,
                    onRetry: _retry,
                    onManualEntry: _close,
                  )
                else
                  const _ScanHint(),
                const SizedBox(height: AppTokens.spaceXXL),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Row(
        children: [
          IconButton(
            onPressed: _close,
            tooltip: '关闭',
            icon: const Icon(Icons.close_rounded, color: Colors.white),
          ),
          const Expanded(
            child: Text(
              '扫码添加 TOTP',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            onPressed: _toggleTorch,
            tooltip: _torchOn ? '关闭闪光灯' : '打开闪光灯',
            icon: Icon(
              _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

/// 取景提示条
class _ScanHint extends StatelessWidget {
  const _ScanHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spaceL,
        vertical: AppTokens.spaceM,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(150),
        borderRadius: BorderRadius.circular(AppTokens.radiusM),
      ),
      child: const Text(
        '将验证器二维码对准取景框，\n识别到 otpauth:// 后会自动填入密钥',
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.white, fontSize: 13, height: 1.6),
      ),
    );
  }
}

/// 扫到非 TOTP 二维码：不弹模态框打断，就地提示并允许重试
class _InvalidNotice extends StatelessWidget {
  const _InvalidNotice({
    required this.message,
    required this.onRetry,
    required this.onManualEntry,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onManualEntry;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.all(AppTokens.spaceL),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(190),
        borderRadius: BorderRadius.circular(AppTokens.radiusM),
        border: Border.all(color: colorScheme.error.withValues(alpha: 0.6)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.5,
            ),
          ),
          const SizedBox(height: AppTokens.spaceM),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(onPressed: onRetry, child: const Text('重新扫描')),
              const SizedBox(width: AppTokens.spaceS),
              TextButton(onPressed: onManualEntry, child: const Text('手动填写')),
            ],
          ),
        ],
      ),
    );
  }
}

/// 相机不可用（无权限 / 无摄像头 / 桌面端）：给出可执行的替代路径
class _CameraUnavailable extends StatelessWidget {
  const _CameraUnavailable({required this.onManualEntry});

  final VoidCallback onManualEntry;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppTokens.spaceXXL),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.no_photography_rounded,
              size: AppTokens.stateIconSize,
              color: Colors.white70,
            ),
            const SizedBox(height: AppTokens.spaceXL),
            const Text(
              '无法打开相机',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppTokens.spaceS),
            const Text(
              '请检查相机权限，或改用「手动填写」输入 TOTP 密钥',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white70,
                fontSize: 13,
                height: 1.6,
              ),
            ),
            const SizedBox(height: AppTokens.spaceXL),
            FilledButton.icon(
              onPressed: onManualEntry,
              icon: const Icon(Icons.keyboard_alt_outlined),
              label: const Text('手动填写'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 取景框：四周压暗 + 白色四角
class _ScanFramePainter extends CustomPainter {
  const _ScanFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.width * 0.68;
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2 - 40),
      width: side,
      height: side,
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(16));

    final dim = Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final window = Path()..addRRect(rrect);
    canvas.drawPath(
      Path.combine(PathOperation.difference, dim, window),
      Paint()..color = Colors.black.withAlpha(120),
    );

    final corner = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    const len = 26.0;
    final l = rect.left;
    final t = rect.top;
    final r = rect.right;
    final b = rect.bottom;

    for (final (from, to) in [
      (Offset(l, t + len), Offset(l, t)),
      (Offset(l, t), Offset(l + len, t)),
      (Offset(r - len, t), Offset(r, t)),
      (Offset(r, t), Offset(r, t + len)),
      (Offset(l, b - len), Offset(l, b)),
      (Offset(l, b), Offset(l + len, b)),
      (Offset(r - len, b), Offset(r, b)),
      (Offset(r, b), Offset(r, b - len)),
    ]) {
      canvas.drawLine(from, to, corner);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
