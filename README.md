# Vaultly

<p align="center">
  <img src="assets/logo.png" width="120" alt="Vaultly Logo">
</p>

<p align="center">
  <strong>跨平台密码与敏感信息管理器</strong>
</p>

<p align="center">
  <a href="https://github.com/morning-start/vaultly/releases">
    <img src="https://img.shields.io/github/v/release/morning-start/vaultly?include_prereleases&style=flat-square" alt="Release">
  </a>
  <a href="https://github.com/morning-start/vaultly/actions">
    <img src="https://img.shields.io/github/actions/workflow/status/morning-start/vaultly/build-android.yml?style=flat-square" alt="Build Status">
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/github/license/morning-start/vaultly?style=flat-square" alt="License">
  </a>
</p>

---

## 功能特性

### 核心功能

- **保险库管理** - 安全存储密码、银行卡、笔记等敏感信息
- **TOTP 双因素认证** - 支持二维码扫描和手动添加 2FA
- **密码生成器** - 生成高强度随机密码
- **自动锁定** - 离开应用后自动锁定保护隐私
- **iOS 自动填充** - Credential Provider 扩展仅向系统提交域名与用户名，密码保持加密并在设备验证后回填（需自行签名启用扩展能力）

### 同步与备份

- **WebDAV 同步** - 通过 WebDAV 协议在多设备间同步数据
- **加密存储** - 所有数据使用 AES-256 加密
- **本地安全** - 敏感信息存储在系统安全区域

### 跨平台支持

| 平台 | 支持状态 | 下载 |
|------|---------|------|
| Android | ✅ 完全支持 | [Releases](https://github.com/morning-start/vaultly/releases) |
| iOS | ✅ 构建支持（未签名 IPA，需自行签名） | [Releases](https://github.com/morning-start/vaultly/releases) |
| Windows | 🚧 开发中 | - |
| macOS | 🚧 开发中 | - |
| Linux | 🚧 开发中 | - |

---

## 下载安装

### Android

1. 访问 [Releases 页面](https://github.com/morning-start/vaultly/releases)
2. 根据设备架构下载对应 APK：
   - **v8** (ARM64) - 现代 Android 设备（推荐）
   - **v7** (ARMv7) - 旧 Android 设备
3. 在设备上安装 APK

> **提示**: 首次安装可能需要在设置中允许"未知来源"应用安装

### iOS

1. 访问 [Releases 页面](https://github.com/morning-start/vaultly/releases)，下载 `vaultly-{版本}-ios-unsigned.ipa`
2. 使用 Xcode、Apple Configurator 或第三方签名工具，以您的 Apple 开发者证书签名
3. 签名后安装到 iPhone / iPad

> **提示**: 仓库发布的 IPA 为未签名产物，不能直接安装；需要自备 Apple 开发者签名环境。已配置 Face ID、相机、相册权限说明。使用 iOS 自动填充时，签名用的 Provisioning Profile 需为宿主 App 与 `CredentialProvider` 扩展启用 App Groups、Keychain Sharing、AutoFill Credential Provider 能力。

### 系统要求

- **Android**: 6.0 (API 23) 或更高版本
- **iOS**: iOS 13.0 或更高版本
- **存储空间**: 至少 50MB 可用空间
- **权限**: 相机（用于二维码扫描）、Face ID / Touch ID（可选）、相册（可选）

---

## 快速开始

### 首次使用

1. **设置主密码** - 创建强密码保护您的保险库
2. **添加条目** - 点击"+"添加密码或其他敏感信息
3. **配置同步** - 可选，设置 WebDAV 同步实现多设备备份

### 添加 TOTP

1. 进入添加条目页面
2. 选择"TOTP"类型
3. 扫描二维码或手动输入密钥
4. 验证码将自动生成

---

## 技术栈

- **框架**: [Flutter](https://flutter.dev/) (Material 3)
- **语言**: Dart ^3.10.8
- **状态管理**: [Riverpod](https://riverpod.dev/)
- **路由**: [Go Router](https://pub.dev/packages/go_router)（AuthStatus 状态机守卫）
- **核心领域层**: [packages/vaultly_core](packages/vaultly_core) - 纯 Dart 包（加密/模型/合并），App、桌面宿主、CLI 共用
- **本地存储**: [Flutter Secure Storage](https://pub.dev/packages/flutter_secure_storage)（原子写 + 写前备份）
- **加密**: AES-256-GCM + Argon2id + HKDF（[pointycastle](https://pub.dev/packages/pointycastle) / [encrypt](https://pub.dev/packages/encrypt)）
- **二维码**: [mobile_scanner](https://pub.dev/packages/mobile_scanner)
- **WebDAV 同步**: [webdav_client](https://pub.dev/packages/webdav_client)

---

## 开发

### 环境要求

- Flutter SDK 3.38.9+
- Dart SDK 3.10.8+
- Android SDK (用于 Android 构建)
- Xcode (用于 iOS 构建)

### 本地运行

```bash
# 克隆仓库
git clone https://github.com/morning-start/vaultly.git
cd vaultly

# 获取依赖
flutter pub get

# 运行应用
flutter run
```

### 构建发布版本

```bash
# Android APK
flutter build apk --release --split-per-abi

# Android App Bundle
flutter build appbundle --release

# iOS（需 macOS + Xcode；未签名构建，产物为 build/ios/iphoneos/Runner.app）
flutter build ios --release --no-codesign

# iOS（已配置签名时直接导出 IPA）
flutter build ipa --release
```

---

## 项目结构

```
vaultly/
├── lib/                  # Flutter 应用（feature-first 分层）
│   ├── core/             # 路由守卫、自动锁定、应用信息
│   ├── features/         # 业务特性（auth / vault / sync / tools / settings）
│   │   └── */            # 每个 feature 内分 data / domain / presentation
│   ├── shared/widgets/   # 跨特性通用组件
│   ├── ui/theme/         # 设计令牌与明暗主题
│   └── main.dart         # 入口
├── packages/vaultly_core/ # 纯 Dart 核心领域包（加密/模型/合并，独立测试）
├── test/                 # App 层测试
├── docs/                 # 项目文档（索引见 docs/README.md）
├── android|ios|windows|macos|linux|web/  # 平台宿主
├── .github/workflows/    # CI/CD 配置
└── pubspec.yaml          # 项目配置
```

---

## 文档

- [文档索引](docs/README.md) - 全部文档导航
- [架构决策记录](docs/03-架构与ADR.md) - ADR-001~005（架构重构）
- [多客户端架构 ADR-006](docs/08-多客户端架构与信任边界.md) - 密钥层次/同步墓碑/vaultly_core
- [CI/CD 流程](CICD.md) - 自动化构建和发布说明
- [CHANGELOG](CHANGELOG.md) - 版本变更记录

---

## 安全说明

### 数据加密

- 主密码使用 Argon2id（64MB 内存）密钥派生，HKDF 域分离
- DEK/KEK 两层密钥：随机数据密钥加密数据，改主密码无需重加密
- 保险库数据使用 AES-256-GCM 字段级加密
- 密钥存储在系统安全区域（Android Keystore / iOS Keychain），写前备份 + 原子写

### 隐私保护

- 所有数据本地存储，不上传至第三方服务器
- WebDAV 同步使用 HTTPS 加密传输
- 剪贴板自动清理防止密码泄露

### 安全建议

1. 设置强主密码（至少 12 位，包含大小写字母、数字和符号）
2. 定期通过 WebDAV 备份数据
3. 不要在公共设备上保存主密码

---

## 贡献

欢迎提交 Issue 和 Pull Request！

### 提交规范

- 使用 [Conventional Commits](https://www.conventionalcommits.org/) 规范
- 提交前运行 `flutter analyze` 和 `flutter test`
- 确保代码通过 CI/CD 检查

---

## 许可证

本项目采用 [MIT 许可证](LICENSE) 开源。

---

## 致谢

感谢所有为 Vaultly 做出贡献的开发者！

---

<p align="center">
  Made with ❤️ by <a href="https://github.com/morning-start">Morning Start</a>
</p>
