import CoreImage.CIFilterBuiltins
import Network
import OSLog
import RemoteCore
import SafariServices
import SwiftUI

@main struct MacRemote: App {
  private let host = HostModel()
  var body: some Scene {
    MenuBarExtra("Mac Remote", systemImage: "computermouse") { Menu(host: host) }.menuBarExtraStyle(
      .window)
  }
}
final class HostModel: ObservableObject {
  @Published var message = "同じLANのiPhoneから接続できます"
  @Published var paused = false {
    didSet {
      if paused { reset() }
      status()
    }
  }
  @Published var qr: NSImage?
  @Published var permissionNotice = ""
  func refreshPermission() {
    let granted = CGPreflightPostEventAccess()
    if granted {
      permissionNotice = "イベント送信は許可されています"
    } else if #available(macOS 27.3, *) {
      permissionNotice =
        "未許可です。確認画面が出ない場合は「プライバシーとセキュリティ」→「System & App Protection Override」→「＋」→「RemoteMac」を確認してください。"
    } else {
      permissionNotice = "未許可です。「プライバシーとセキュリティ」→「アクセシビリティ」でRemoteMacを確認してください。"
    }
    status()
  }
  @Published var pendingName = ""
  @Published var connected = ""
  @Published var devices: [String: String] = Vault.read("devices") ?? [:]
  @Published var paths: [String: String] =
    UserDefaults.standard.dictionary(forKey: "favorites") as? [String: String] ?? [:]
  { didSet { UserDefaults.standard.set(paths, forKey: "favorites") } }
  @Published var videoAccess = ""
  @Published var playerStatus = ""
  private var extensionID: String { Bundle.main.bundleIdentifier! + ".Player" }
  func checkVideoAccess(prompt: Bool = false) {
    let safari = Movie.trusted("com.apple.Safari")
    let tv = Movie.trusted("com.apple.TV")
    videoAccess = "アクセシビリティ（Safari：\(safari ? "許可済み" : "未許可")、TV：\(tv ? "許可済み" : "未許可")）"
    if prompt { videoAccess += "　確認時刻 " + Date().formatted(date: .omitted, time: .standard) }
    if prompt && (!safari || !tv) {
      if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
        ["com.apple.Safari", "com.apple.TV"].contains(id), !Movie.trusted(id)
      {
        _ = Movie.trusted(id, prompt: true)
      } else {
        videoAccess += " 対象アプリを前面にして確認してください。"
      }
    }
    playerStatus = "Safari拡張 Player を確認中…"
    SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: extensionID) {
      [weak self] state, _ in
      guard let self else { return }
      self.playerStatus =
        state.map { $0.isEnabled ? "Safari拡張 Player：有効" : "Safari拡張 Player：無効" }
        ?? "Safari拡張 Player：登録を確認できません"
      #if DEBUG
        self.diagnostic.notice(
          "\(self.videoAccess,privacy:.public) \(self.playerStatus,privacy:.public)")
      #endif
    }
  }
  func openPlayerSettings() {
    SFSafariApplication.showPreferencesForExtension(withIdentifier: extensionID) {
      [weak self] error in
      if error != nil {
        DispatchQueue.main.async { self?.playerStatus = "Safariの設定 → 機能拡張でPlayerを確認してください。" }
      }
    }
  }
  @Published var videoEnabled = UserDefaults.standard.bool(forKey: "videos") {
    didSet {
      UserDefaults.standard.set(videoEnabled, forKey: "videos")
      reset()
    }
  }
  private var listener: NWListener?, pending: RemoteCore.Link?, active: RemoteCore.Link?,
    links = [RemoteCore.Link]()
  private var invitation = Invitation(), pin = "", activeKey = "", blocked = Set<String>(),
    gate = Gate()
  private let pointer = Pointer(), movie = Movie()
  var now: Double { ProcessInfo.processInfo.systemUptime }
  var unlocked: Bool {
    guard let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
    return (info[kCGSessionOnConsoleKey as String] as? Bool) == true
      && info["CGSSessionScreenIsLocked"] as? Bool != true
      && NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.loginwindow"
  }
  var allowed: Bool { !paused && unlocked && CGPreflightPostEventAccess() }
  init() {
    NSApplication.shared.setActivationPolicy(.accessory)
    for n in [
      NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.willSleepNotification,
      NSWorkspace.screensDidSleepNotification,
    ] {
      NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) {
        [weak self] _ in
        self?.active?.close()
        self?.cancelPair()
      }
    }
    DistributedNotificationCenter.default().addObserver(
      forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main
    ) { [weak self] _ in
      self?.active?.close()
      self?.cancelPair()
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.reset() }
    guard let (id, hash) = makeIdentity() else {
      message = "キーチェーンの鍵を確認してください"
      return
    }
    if videoEnabled { checkVideoAccess() }
    pin = hash
    do {
      let l = try NWListener(using: parameters(identity: id))
      listener = l
      l.service = .init(name: "MacRemote-" + hash.prefix(16), type: service)
      l.newConnectionHandler = { [weak self] c in self?.open(c) }
      l.stateUpdateHandler = { [weak self] s in
        if case .failed = s { self?.message = "ローカルネットワークを許可して再起動してください" }
      }
      l.start(queue: .main)
    } catch { message = error.localizedDescription }
    Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.check() }
  }
  #if DEBUG
    private let diagnostic = Logger(subsystem: "jp.macremote.host", category: "InputStatus")
    private var lastState = ""
    private var received = 0, moves = 0, taps = 0
    private func reportState() {
      let state =
        "connected=\(active != nil) paused=\(paused) unlocked=\(unlocked) eventAccess=\(CGPreflightPostEventAccess()) inputs=\(received) moves=\(moves) clicks=\(taps)"
      guard lastState != state else { return }
      lastState = state
      diagnostic.notice("\(state,privacy:.public)")
    }
  #endif
  func check() {
    #if DEBUG
      reportState()
    #endif
    if invitation.expired(at: now) && (qr != nil || pending != nil) { cancelPair() }
    for link in links where now - link.seen > (link === active ? 2 : link === pending ? 90 : 8) {
      link.close()
    }
    if !permissionNotice.isEmpty && CGPreflightPostEventAccess() { permissionNotice = "" }
    if active != nil {
      if !allowed { reset() }
      status()
    }
  }
  func status() { active?.send(.status(ProcessInfo.processInfo.hostName, allowed)) }
  func reset() {
    gate.release(pointer.apply)
    pointer.apply(.reset)
    movie.stop()
  }
  func pair() {
    cancelPair()
    guard !pin.isEmpty, unlocked else { return }
    let secret = invitation.issue(at: now)
    let filter = CIFilter.qrCodeGenerator()
    filter.message = try! JSONEncoder().encode(
      Ticket(ProcessInfo.processInfo.hostName, pin, secret))
    guard let image = filter.outputImage?.transformed(by: .init(scaleX: 5, y: 5)) else { return }
    let rep = NSCIImageRep(ciImage: image)
    let result = NSImage(size: rep.size)
    result.addRepresentation(rep)
    qr = result
  }
  func cancelPair() {
    qr = nil
    invitation = Invitation()
    pending?.close()
    pending = nil
    pendingName = ""
  }
  func open(_ c: NWConnection) {
    guard links.count < 8, unlocked else { return c.cancel() }
    let link = RemoteCore.Link(c)
    links.append(link)
    link.closed = { [weak self, weak link] in
      guard let self, let link else { return }
      self.links.removeAll { $0 === link }
      if self.active === link {
        self.reset()
        self.active = nil
        self.connected = ""
        self.activeKey = ""
      }
      if self.pending === link {
        self.pending = nil
        self.pendingName = ""
      }
    }
    link.receive = { [weak self, weak link] p in if let link { self?.handle(p, link) } }
    link.start()
  }
  func handle(_ packet: Packet, _ link: RemoteCore.Link) {
    switch packet {
    case .hello(let key, let name)
    where link !== active && link !== pending && !key.isEmpty && unlocked:
      if invitation.consume(key, at: now) {
        qr = nil
        pending = link
        pendingName = name.isEmpty ? "iPhone" : String(name.prefix(40))
        return
      }
      guard devices[key] != nil, !blocked.contains(key), active == nil else { return link.close() }
      connect(link, key)
    case .input(let n, let a) where link === active:
      #if DEBUG
        if let a {
          received += 1
          if case .move = a { moves += 1 }
          if a == .left || a == .right { taps += 1 }
        }
      #endif
      if !allowed {
        reset()
        if !gate.accept(n, nil, authenticated: true, allowed: true, sink: { _ in }) { link.close() }
        status()
        return
      }
      var accepted = [Action]()
      guard
        gate.accept(
          n, a, authenticated: devices[activeKey] != nil, allowed: true,
          sink: { accepted.append($0) })
      else { return link.close() }
      for event in accepted { perform(event) }
      if a == .left || a == .right { link.send(.clicked(a == .right)) }
    default: link.close()
    }
  }
  func approve() {
    guard let link = pending, !invitation.expired(at: now), unlocked else { return cancelPair() }
    var updated = devices
    let key = token()
    updated[key] = pendingName
    guard Vault.save("devices", updated) else {
      message = "保存できません"
      return
    }
    devices = updated
    pending = nil
    pendingName = ""
    active?.close()
    link.send(.registered(key))
    connect(link, key)
  }
  func forget(_ key: String) {
    var updated = devices
    updated[key] = nil
    guard Vault.save("devices", updated) else {
      message = "解除できません"
      return
    }
    devices = updated
    if activeKey == key { active?.close() }
  }
  func disconnect() {
    blocked.insert(activeKey)
    active?.close()
  }
  func resume() {
    blocked.removeAll()
    objectWillChange.send()
  }
  var hasBlocked: Bool { !blocked.isEmpty }
  func connect(_ link: RemoteCore.Link, _ key: String) {
    active = link
    link.seen = now
    activeKey = key
    connected = devices[key] ?? ""
    gate = Gate()
    status()
  }
  func perform(_ action: Action) {
    switch action {
    case .apps:
      active?.send(
        .library(
          paths.map {
            Item(
              $0.key, URL(fileURLWithPath: $0.value).deletingPathExtension().lastPathComponent,
              icon($0.value))
          }, audio(action)))
    case .launch(let key):
      if let path = paths[key] {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
      }
    case .volume, .output, .mute: active?.send(.sound(audio(action)))
    case .video, .step, .toggle:
      pointer.hide()
      guard videoEnabled else {
        active?.send(.movie("", false, "Macで動画連携を許可してください"))
        return
      }
      movie.permitted = { [weak self] in self?.allowed == true && self?.videoEnabled == true }
      movie.run(action) { [weak link = active] in link?.send($0) }
    default:
      if action == .reset { movie.stop() }
      pointer.apply(action)
    }
  }
  func add() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.applicationBundle]
    p.canChooseDirectories = false
    NSApp.activate(ignoringOtherApps: true)
    if p.runModal() == .OK, let url = p.url, paths.count < 24, !paths.values.contains(url.path) {
      paths[UUID().uuidString] = url.path
    }
  }
}
struct Menu: View {
  @ObservedObject var host: HostModel
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        Label("Mac Remote", systemImage: "computermouse").font(.title2.bold())
        Text(host.connected.isEmpty ? host.message : "接続中　" + host.connected)
        if !CGPreflightPostEventAccess() {
          Button("マウス操作のイベント送信を許可") {
            CGRequestPostEventAccess()
            host.refreshPermission()
          }
        }
        if #available(macOS 27.3, *), !CGPreflightPostEventAccess() {
          Text("通常の許可で操作できない場合のみ、Mac全体とすべてのアプリの制御を許可できます。すべてのデータにアクセスできる強い権限です。").font(.caption)
          Button("Mac全体の操作許可をリクエスト") {
            let options: [String: Any] = [
              kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true,
              kAXTrustedCheckOptionTargetBundleIdentifier as String:
                kAXTrustedCheckTargetAllApplications,
            ]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
            host.refreshPermission()
          }
        }
        if !host.permissionNotice.isEmpty {
          Text(host.permissionNotice).font(.callout).fixedSize(horizontal: false, vertical: true)
          Button("許可状態を再確認") { host.refreshPermission() }
        }
        Toggle("操作を一時停止", isOn: $host.paused)
        if !host.connected.isEmpty { Button("強制切断") { host.disconnect() } }
        if host.hasBlocked { Button("再接続を許可") { host.resume() } }
        Divider()
        if let qr = host.qr {
          Image(nsImage: qr).interpolation(.none).resizable().frame(width: 210, height: 210)
            .padding(16).background(.white)
          Text("iPhoneで読み取る（90秒間有効）")
          Button("中止") { host.cancelPair() }
        } else if !host.pendingName.isEmpty {
          Text(host.pendingName + " の操作を許可しますか？")
          HStack {
            Button("承認") { host.approve() }
            Button("拒否") { host.cancelPair() }
          }
        } else {
          Button("iPhoneを登録") { host.pair() }
        }
        ForEach(host.devices.keys.sorted(), id: \.self) { key in
          HStack {
            Text(host.devices[key] ?? "")
            Spacer()
            Button("登録解除") { host.forget(key) }
          }
        }
        Divider()
        Toggle("動画連携", isOn: $host.videoEnabled)
        if host.videoEnabled {
          VStack(alignment: .leading, spacing: 6) {
            Text(host.videoAccess)
            Button("アクセシビリティを確認") { host.checkVideoAccess(prompt: true) }
            Text(host.playerStatus)
            Button("Safariの機能拡張設定を開く") { host.openPlayerSettings() }
            Text("TVのオートメーションは初回の動画操作時に確認します。")
          }.font(.callout).fixedSize(horizontal: false, vertical: true)
            .onAppear { host.checkVideoAccess() }
        }
        Divider()
        Button("お気に入りに追加") { host.add() }
        ForEach(host.paths.keys.sorted(), id: \.self) { key in
          HStack {
            Text(URL(fileURLWithPath: host.paths[key] ?? "").lastPathComponent)
            Spacer()
            Button("削除") { host.paths[key] = nil }
          }
        }
        Button("終了") { NSApp.terminate(nil) }
      }.padding()
    }.frame(width: 320, height: 510)
  }
}
