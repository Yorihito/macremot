import SafariServices

final class Handler: SFSafariExtensionHandler {
  override func messageReceivedFromContainingApp(
    withName name: String, userInfo: [String: Any]? = nil
  ) {
    guard name == "control" else { return }
    SFSafariApplication.getActiveWindow { window in
      window?.getActiveTab { tab in
        tab?.getActivePage { page in
          page?.dispatchMessageToScript(withName: name, userInfo: userInfo)
        }
      }
    }
  }
  override func messageReceived(
    withName name: String, from page: SFSafariPage, userInfo: [String: Any]? = nil
  ) {
    guard name == "reply", let nonce = userInfo?["nonce"] as? String,
      UUID(uuidString: nonce) != nil, let value = userInfo?["value"] as? String
    else { return }
    DistributedNotificationCenter.default().postNotificationName(
      .init("MacRemote." + nonce), object: value, userInfo: nil, deliverImmediately: true)
  }
}
