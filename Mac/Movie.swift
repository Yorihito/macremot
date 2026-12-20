import AppKit
import RemoteCore
import SafariServices

final class Movie {
  static func trusted(_ id: String, prompt: Bool = false) -> Bool {
    var options: [String: Any] = [
      kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt
    ]
    if #available(macOS 27.3, *) {
      options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = id
    }
    return AXIsProcessTrustedWithOptions(options as CFDictionary)
  }
  var permitted: () -> Bool = { false }
  private var track = ""
  private var observer: NSObjectProtocol?, generation = UUID(), target = "", site = "", last = 0.0
  private var busy = false, fine = true
  private let tv = "com.apple.TV", safari = "com.apple.Safari"
  private var front: String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
  private var now: Double { ProcessInfo.processInfo.systemUptime }
  func stop() {
    generation = UUID()
    track = ""
    target = ""
    site = ""
    busy = false
    fine = true
    if let observer {
      DistributedNotificationCenter.default().removeObserver(observer)
      self.observer = nil
    }
  }
  func run(_ action: Action, _ reply: @escaping (Packet) -> Void) {
    if action == .video { stop() } else if busy || target.isEmpty { return }
    var step = 0
    var precise = false
    if case .step(let n, let p) = action {
      guard (-24...24).contains(n), n != 0, !p || fine else { return }
      if ((front == safari && (!p || site == "YouTube")) || (front == tv && !fine))
        && now - last < 0.085
      {
        return
      }
      step = n
      precise = p
      last = now
    }
    let reject: (String) -> Void = { hint in
      self.stop()
      reply(.movie("", false, hint))
    }
    guard [safari, tv].contains(front) else { return reject("SafariかTVを前面にしてください") }
    guard Self.trusted(front) else { return reject("Macで対象アプリのアクセシビリティ許可を確認してください") }
    let fail = {
      self.stop()
      reply(.movie("", false, "動画を一度クリックしてください"))
    }
    if front == tv && (target == tv || action == .video) {
      guard tvFocused(), permitted() else { return fail() }
      target = tv
      let script = """
        tell application id "com.apple.TV"
        if not frontmost then return "no"
        if player state is not playing and player state is not paused then return "no"
        set trackID to persistent ID of current track
        if trackID is missing value then return "no"
        if \(action == .video) then return "id-" & trackID
        if trackID is not "\(track)" then return "no"
        if not frontmost then return "no"
        if \(action == .toggle) then
        playpause
        else if \(step) is not 0 then
        if \(!fine) then return "skip"
        if \(precise) and player state is playing then pause
        set goal to (player position) + (\(step * (precise ? 1 : 10)))
        if goal < 0 then set goal to 0
        try
        set player position to goal
        set diff to (player position) - goal
        if diff > 0.6 or diff < -0.6 then return "unsupported"
        on error
        return "unsupported"
        end try
        end if
        return "ok"
        end tell
        """
      var error: NSDictionary?
      let result = NSAppleScript(source: script)?.executeAndReturnError(&error).stringValue
      if let value = result, value.hasPrefix("id-"), value.count > 3,
        value.dropFirst(3).allSatisfy({ $0.isHexDigit })
      {
        track = String(value.dropFirst(3))
        reply(.movie("TV", true, ""))
      } else if result == "skip" {
        if skipTV(step) {
          reply(.movie("TV", false, ""))
        } else {
          stop()
          reply(.movie("", false, "TVの10秒ボタンを確認できません"))
        }
      } else if result == "unsupported" {
        fine = false
        reply(.movie("TV", false, "位置指定不可・次の操作から10秒ボタンを使用"))
      } else if (error?[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1743 {
        reject("Macのオートメーション設定でRemoteMacによるTVの操作を許可してください")
      } else if result == "ok" {
        reply(.movie("TV", fine, ""))
      } else {
        fail()
      }
      return
    }
    guard front == safari, webFocused(), target != tv else { return fail() }
    busy = true
    let nonce = UUID().uuidString
    let gen = UUID()
    generation = gen
    let center = DistributedNotificationCenter.default()
    observer = center.addObserver(forName: .init("MacRemote." + nonce), object: nil, queue: .main) {
      [weak self] note in
      guard let self, self.generation == gen else { return }
      self.busy = false
      self.generation = UUID()
      if let o = self.observer {
        center.removeObserver(o)
        self.observer = nil
      }
      guard let value = note.object as? String, self.front == self.safari, self.permitted(),
        self.webFocused()
      else { return fail() }
      if value == "coarse" && self.site == "Netflix" {
        self.fine = false
        reply(.movie("Netflix", false, "1秒移動を確認できません"))
        return
      }
      let fields = value.components(separatedBy: "|")
      guard fields.count == 3, ["YouTube", "Netflix"].contains(fields[0]),
        UUID(uuidString: fields[1]) != nil,
        self.target.isEmpty || (self.site == fields[0] && self.target == fields[1])
      else { return fail() }
      self.site = fields[0]
      self.target = fields[1]
      if !fields[2].isEmpty {
        guard self.now - self.last < 0.24 || action == .toggle else { return fail() }
        self.key(fields[2])
      }
      reply(.movie(self.site, self.fine, ""))
    }
    let info: [String: Any] = [
      "nonce": nonce, "expected": target, "delta": step, "precise": precise,
      "toggle": action == .toggle,
      "until": Date().timeIntervalSince1970 * 1000 + (action == .video ? 1500 : 240),
    ]
    SFSafariApplication.dispatchMessage(
      withName: "control", toExtensionWithIdentifier: Bundle.main.bundleIdentifier! + ".Player",
      userInfo: info
    ) { [weak self] error in
      guard error != nil else { return }
      DispatchQueue.main.async {
        if self?.generation == gen { reject("Safariの機能拡張でPlayerを有効にしてください") }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
      if self?.generation == gen { reject("Playerのサイト許可を確認し、動画ページを再読み込みしてください") }
    }
  }
  func attribute(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var item: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, name as CFString, &item) == .success else { return nil }
    return item
  }
  func focusRole() -> String? {
    guard AXIsProcessTrusted(),
      let raw = attribute(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)
    else { return nil }
    return attribute(raw as! AXUIElement, kAXRoleAttribute) as? String
  }
  func tvFocused() -> Bool {
    guard AXIsProcessTrusted() else { return false }
    guard let role = focusRole() else { return false }
    return !["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role)
  }
  func webFocused() -> Bool {
    guard let role = focusRole() else { return false }
    return canControl(
      safari, front: front,
      focused: ["AXWebArea", "AXGroup", "AXVideo", "AXButton"].contains(role),
      editing: role.contains("Text"))
  }
  func key(_ name: String) {
    let codes: [String: CGKeyCode] = [
      "j": 38, "k": 40, "l": 37, "comma": 43, "period": 47, "space": 49, "left": 123, "right": 124,
    ]
    guard let code = codes[name], let app = NSWorkspace.shared.frontmostApplication,
      app.bundleIdentifier == safari, webFocused(), CGPreflightPostEventAccess()
    else { return }
    for down in [true, false] {
      let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
      e?.flags = []
      e?.postToPid(app.processIdentifier)
    }
  }
  func skipTV(_ n: Int) -> Bool {
    guard front == tv, tvFocused(), permitted(),
      let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
    else { return false }
    let names =
      n > 0
      ? ["Skip Forward 10 Seconds", "10秒進む", "10秒送り"] : ["Skip Back 10 Seconds", "10秒戻る", "10秒戻す"]
    var nodes = [AXUIElementCreateApplication(pid)]
    var count = 0
    while let e = nodes.popLast(), count < 250 {
      count += 1
      if attribute(e, kAXRoleAttribute) as? String == "AXButton",
        let label = attribute(e, kAXDescriptionAttribute) as? String, names.contains(label),
        front == tv
      {
        return AXUIElementPerformAction(e, kAXPressAction as CFString) == .success
      }
      nodes += attribute(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    return false
  }
}
