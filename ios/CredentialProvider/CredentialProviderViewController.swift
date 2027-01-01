import AuthenticationServices
import CryptoKit
import Foundation
import LocalAuthentication
import UIKit

/// iOS 密码自动填充扩展（Credential Provider）。
///
/// 元数据边界（ADR-006 §4.4 / D-015）：
/// - 明文索引只含 `(域名, 用户名)` 与展示标题，用于候选列表；
/// - 密码保存在 App Group 中的 AES-256-GCM 密文里，密钥在共享 Keychain；
/// - 用户选中账号并通过设备身份验证后才解密并回填密码；
/// - 不做静默填充，`provideCredentialWithoutUserInteraction` 一律要求交互。
final class CredentialProviderViewController: ASCredentialProviderViewController,
  UITableViewDataSource, UITableViewDelegate
{
  private var entries: [AutofillIndexEntry] = []
  private let titleLabel = UILabel()
  private let cancelButton = UIButton(type: .system)
  private let tableView = UITableView(frame: .zero, style: .plain)
  private let emptyLabel = UILabel()

  override func viewDidLoad() {
    super.viewDidLoad()
    setupViews()
    loadCandidates(serviceIdentifiers: nil)
  }

  // MARK: - ASCredentialProviderViewController

  override func prepareCredentialList(
    for serviceIdentifiers: [ASCredentialServiceIdentifier]
  ) {
    loadCandidates(serviceIdentifiers: serviceIdentifiers)
  }

  override func provideCredentialWithoutUserInteraction(
    for credentialIdentity: ASPasswordCredentialIdentity
  ) {
    extensionContext.cancelRequest(
      withError: makeError(.userInteractionRequired)
    )
  }

  override func prepareInterfaceToProvideCredential(
    for credentialIdentity: ASPasswordCredentialIdentity
  ) {
    guard
      let recordIdentifier = credentialIdentity.recordIdentifier,
      let entry = loadIndexEntries().first(where: {
        $0.id == recordIdentifier
      })
    else {
      extensionContext.cancelRequest(
        withError: makeError(.credentialIdentityNotFound)
      )
      return
    }
    authenticateAndFill(entry)
  }

  // MARK: - UITableViewDataSource / Delegate

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int)
    -> Int
  {
    entries.count
  }

  func tableView(
    _ tableView: UITableView,
    cellForRowAt indexPath: IndexPath
  ) -> UITableViewCell {
    let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
    let entry = entries[indexPath.row]
    cell.textLabel?.text = entry.title.isEmpty ? entry.domain : entry.title
    cell.detailTextLabel?.text = entry.username.isEmpty
      ? entry.domain
      : "\(entry.username) · \(entry.domain)"
    cell.detailTextLabel?.textColor = .secondaryLabel
    cell.accessoryType = .disclosureIndicator
    return cell
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    authenticateAndFill(entries[indexPath.row])
  }

  // MARK: - UI

  private func setupViews() {
    view.backgroundColor = .systemBackground

    titleLabel.text = "Vaultly 自动填充"
    titleLabel.font = .preferredFont(forTextStyle: .headline)
    titleLabel.textAlignment = .center

    cancelButton.setTitle("取消", for: .normal)
    cancelButton.addTarget(
      self,
      action: #selector(cancelTapped),
      for: .touchUpInside
    )

    tableView.dataSource = self
    tableView.delegate = self
    tableView.tableFooterView = UIView()

    emptyLabel.text = "没有可用于此登录的账号\n请先在 Vaultly 中解锁并开启 iOS 自动填充"
    emptyLabel.font = .preferredFont(forTextStyle: .body)
    emptyLabel.textColor = .secondaryLabel
    emptyLabel.numberOfLines = 0
    emptyLabel.textAlignment = .center
    emptyLabel.isHidden = true

    [titleLabel, cancelButton, tableView, emptyLabel].forEach {
      $0.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview($0)
    }

    NSLayoutConstraint.activate([
      cancelButton.leadingAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.leadingAnchor,
        constant: 16
      ),
      cancelButton.topAnchor.constraint(
        equalTo: view.safeAreaLayoutGuide.topAnchor,
        constant: 12
      ),
      titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      titleLabel.centerYAnchor.constraint(equalTo: cancelButton.centerYAnchor),
      tableView.topAnchor.constraint(
        equalTo: cancelButton.bottomAnchor,
        constant: 12
      ),
      tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      emptyLabel.centerXAnchor.constraint(equalTo: tableView.centerXAnchor),
      emptyLabel.centerYAnchor.constraint(equalTo: tableView.centerYAnchor),
      emptyLabel.leadingAnchor.constraint(
        greaterThanOrEqualTo: view.leadingAnchor,
        constant: 24
      ),
      emptyLabel.trailingAnchor.constraint(
        lessThanOrEqualTo: view.trailingAnchor,
        constant: -24
      ),
    ])
  }

  @objc private func cancelTapped() {
    extensionContext.cancelRequest(withError: makeError(.userCanceled))
  }

  // MARK: - Data

  private func loadIndexEntries() -> [AutofillIndexEntry] {
    guard
      let data = AutofillSharedStorage.readFile(
        AutofillConstants.indexFileName
      ),
      let index = try? JSONDecoder().decode(AutofillIndex.self, from: data)
    else {
      return []
    }
    return index.entries
  }

  private func loadCandidates(
    serviceIdentifiers: [ASCredentialServiceIdentifier]?
  ) {
    let all = loadIndexEntries()
    let filtered: [AutofillIndexEntry]
    if let serviceIdentifiers = serviceIdentifiers,
      !serviceIdentifiers.isEmpty
    {
      filtered = all.filter { entry in
        serviceIdentifiers.contains { identifier in
          matches(domain: entry.domain, identifier: identifier.identifier)
        }
      }
    } else {
      filtered = all
    }
    entries = filtered.sorted {
      $0.title.lowercased() < $1.title.lowercased()
    }
    tableView.reloadData()
    emptyLabel.isHidden = !entries.isEmpty
  }

  private func matches(domain: String, identifier: String) -> Bool {
    let normalized = normalizeServiceIdentifier(identifier)
    if normalized.isEmpty || domain.isEmpty || normalized == domain {
      return normalized == domain && !domain.isEmpty
    }
    return normalized.hasSuffix(".\(domain)")
      || domain.hasSuffix(".\(normalized)")
  }

  private func normalizeServiceIdentifier(_ identifier: String) -> String {
    var value = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    let candidate = value.contains("://") ? value : "https://\(value)"
    if let host = URL(string: candidate)?.host, !host.isEmpty {
      value = host
    }
    while value.hasSuffix(".") {
      value.removeLast()
    }
    if value.hasPrefix("www.") {
      value.removeFirst(4)
    }
    return value
  }

  // MARK: - Authentication & Fill

  private func authenticateAndFill(_ entry: AutofillIndexEntry) {
    guard
      AutofillSharedStorage.readFile(AutofillConstants.payloadFileName) != nil
    else {
      showErrorAndCancel("请先在 Vaultly 中解锁以刷新自动填充数据")
      return
    }

    let context = LAContext()
    context.localizedCancelTitle = "取消"
    var policyError: NSError?
    guard
      context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError)
    else {
      showErrorAndCancel("请先在系统设置中设置设备密码后再使用自动填充")
      return
    }

    context.evaluatePolicy(
      .deviceOwnerAuthentication,
      localizedReason: "验证身份以使用 Vaultly 填充密码"
    ) { [weak self] success, _ in
      DispatchQueue.main.async {
        guard let self = self else { return }
        if success {
          self.fill(entry)
        } else {
          self.extensionContext.cancelRequest(
            withError: self.makeError(.userCanceled)
          )
        }
      }
    }
  }

  private func fill(_ entry: AutofillIndexEntry) {
    guard
      let envelopeData = AutofillSharedStorage.readFile(
        AutofillConstants.payloadFileName
      )
    else {
      showErrorAndCancel("请先在 Vaultly 中解锁以刷新自动填充数据")
      return
    }

    do {
      guard let key = try AutofillSharedStorage.loadPayloadKey() else {
        showErrorAndCancel("请先在 Vaultly 中解锁以刷新自动填充数据")
        return
      }
      let envelope = try JSONDecoder().decode(
        AutofillPayloadEnvelope.self,
        from: envelopeData
      )
      guard
        let nonceData = Data(base64Encoded: envelope.nonce),
        let ciphertext = Data(base64Encoded: envelope.ciphertext),
        let tag = Data(base64Encoded: envelope.tag)
      else {
        showErrorAndCancel("自动填充数据格式异常，请重新解锁 Vaultly")
        return
      }

      let sealedBox = try AES.GCM.SealedBox(
        nonce: AES.GCM.Nonce(data: nonceData),
        ciphertext: ciphertext,
        tag: tag
      )
      let plainData = try AES.GCM.open(
        sealedBox,
        using: SymmetricKey(data: key)
      )
      let payload = try JSONDecoder().decode(
        AutofillPasswordsPayload.self,
        from: plainData
      )
      guard let password = payload.passwords[entry.id] else {
        showErrorAndCancel("未找到该账号的密码，请重新解锁 Vaultly")
        return
      }

      let credential = ASPasswordCredential(
        user: entry.username,
        password: password
      )
      extensionContext.completeRequest(
        withSelectedCredential: credential,
        completionHandler: nil
      )
    } catch {
      showErrorAndCancel("解密自动填充数据失败，请重新解锁 Vaultly")
    }
  }

  private func showErrorAndCancel(_ message: String) {
    let alert = UIAlertController(
      title: "Vaultly",
      message: message,
      preferredStyle: .alert
    )
    alert.addAction(
      UIAlertAction(title: "好", style: .default) { [weak self] _ in
        guard let self = self else { return }
        self.extensionContext.cancelRequest(
          withError: self.makeError(.userCanceled)
        )
      }
    )
    present(alert, animated: true)
  }

  private func makeError(_ code: ASExtensionError.Code) -> NSError {
    NSError(
      domain: ASExtensionErrorDomain,
      code: code.rawValue,
      userInfo: nil
    )
  }
}
