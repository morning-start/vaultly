import AuthenticationServices
import Flutter
import Foundation
import UIKit

/// Dart ↔ iOS 自动填充桥接。
///
/// 负责：
/// - 在共享 Keychain 中创建/读取 AES-256 负载密钥；
/// - 把 Dart 生成的明文索引与加密负载写入 App Group；
/// - 将 `(域名, 用户名)` 身份元数据同步到 `ASCredentialIdentityStore`。
/// - 关闭自动填充时清空文件、密钥与系统索引。
final class AutofillBridge: NSObject {
  private static let channelName = "com.vaultly/ios_autofill"
  private static var instance: AutofillBridge?

  private let channel: FlutterMethodChannel

  private init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: AutofillBridge.channelName,
      binaryMessenger: messenger
    )
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  static func register(with messenger: FlutterBinaryMessenger) {
    instance = AutofillBridge(messenger: messenger)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getOrCreateKey":
      getOrCreateKey(result: result)
    case "applyAutofillSnapshot":
      applyAutofillSnapshot(call, result: result)
    case "clearPayload":
      clearPayload(result: result)
    case "clearAutofill":
      clearAutofill(result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func getOrCreateKey(result: @escaping FlutterResult) {
    do {
      let key = try AutofillSharedStorage.loadOrCreatePayloadKey()
      DispatchQueue.main.async {
        result(key.base64EncodedString())
      }
    } catch {
      DispatchQueue.main.async {
        result(
          FlutterError(
            code: "AUTOFILL_KEYCHAIN_ERROR",
            message: error.localizedDescription,
            details: nil
          )
        )
      }
    }
  }

  private func applyAutofillSnapshot(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard
      let args = call.arguments as? [String: Any],
      let indexJson = args["indexJson"] as? String,
      let payloadJson = args["payloadJson"] as? String
    else {
      result(
        FlutterError(
          code: "AUTOFILL_INVALID_ARGUMENTS",
          message: "缺少 indexJson 或 payloadJson",
          details: nil
        )
      )
      return
    }

    let index: AutofillIndex
    do {
      index = try JSONDecoder().decode(
        AutofillIndex.self,
        from: Data(indexJson.utf8)
      )
    } catch {
      result(
        FlutterError(
          code: "AUTOFILL_INVALID_SNAPSHOT",
          message: "索引 JSON 解析失败: \(error.localizedDescription)",
          details: nil
        )
      )
      return
    }

    do {
      try AutofillSharedStorage.writeFile(
        Data(indexJson.utf8),
        fileName: AutofillConstants.indexFileName
      )
      try AutofillSharedStorage.writeFile(
        Data(payloadJson.utf8),
        fileName: AutofillConstants.payloadFileName
      )
    } catch {
      result(
        FlutterError(
          code: "AUTOFILL_STORAGE_ERROR",
          message: error.localizedDescription,
          details: nil
        )
      )
      return
    }

    let identities: [ASCredentialIdentity] = index.entries.map { entry in
      ASPasswordCredentialIdentity(
        serviceIdentifier: ASCredentialServiceIdentifier(
          identifier: entry.domain,
          type: .domain
        ),
        user: entry.username,
        recordIdentifier: entry.id
      )
    }
    syncIdentities(identities, result: result)
  }

  private func syncIdentities(
    _ identities: [ASCredentialIdentity],
    result: @escaping FlutterResult
  ) {
    let store = ASCredentialIdentityStore.shared
    store.getState { state, error in
      if let error = error {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "AUTOFILL_IDENTITY_STORE_ERROR",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
        return
      }

      guard state?.isEnabled == true else {
        // 快照已落盘，只是用户尚未在系统设置中启用自动填充
        DispatchQueue.main.async {
          result(false)
        }
        return
      }

      store.removeAllCredentialIdentities { _, removeError in
        if let removeError = removeError {
          DispatchQueue.main.async {
            result(
              FlutterError(
                code: "AUTOFILL_IDENTITY_STORE_ERROR",
                message: removeError.localizedDescription,
                details: nil
              )
            )
          }
          return
        }

        if identities.isEmpty {
          DispatchQueue.main.async {
            result(true)
          }
          return
        }

        store.saveCredentialIdentities(identities) { success, saveError in
          DispatchQueue.main.async {
            if let saveError = saveError {
              result(
                FlutterError(
                  code: "AUTOFILL_IDENTITY_STORE_ERROR",
                  message: saveError.localizedDescription,
                  details: nil
                )
              )
            } else if !success {
              result(
                FlutterError(
                  code: "AUTOFILL_IDENTITY_STORE_ERROR",
                  message: "系统凭据身份库保存失败",
                  details: nil
                )
              )
            } else {
              result(true)
            }
          }
        }
      }
    }
  }

  private func clearPayload(result: @escaping FlutterResult) {
    AutofillSharedStorage.deleteFile(AutofillConstants.payloadFileName)
    result(nil)
  }

  private func clearAutofill(result: @escaping FlutterResult) {
    AutofillSharedStorage.deleteFile(AutofillConstants.indexFileName)
    AutofillSharedStorage.deleteFile(AutofillConstants.payloadFileName)
    AutofillSharedStorage.deletePayloadKey()

    ASCredentialIdentityStore.shared.removeAllCredentialIdentities { _, error in
      DispatchQueue.main.async {
        if let error = error {
          result(
            FlutterError(
              code: "AUTOFILL_IDENTITY_STORE_ERROR",
              message: error.localizedDescription,
              details: nil
            )
          )
        } else {
          result(nil)
        }
      }
    }
  }
}
