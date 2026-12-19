import Network
import RemoteCore
import SwiftUI

final class Client: ObservableObject {
  @Published var online = false
  @Published var name = "Mac Remote"
  @Published var notice = "Macを登録してください"
  @Published var epoch = 0
  @Published var items = [Item]()
  @Published var sound = Sound()
  @Published var movie = ""
  @Published var fine = false
  @Published var hint = ""
  private var ticket: Ticket? = Vault.read("host"), browser: NWBrowser?, link: RemoteCore.Link?,
    registering = false, active = false
  private var number: UInt64 = 0, delta: Action?, frame: CADisplayLink?, started = 0.0
  private var now: Double { ProcessInfo.processInfo.systemUptime }
  init() {
    frame = CADisplayLink(target: self, selector: #selector(flush))
    frame?.add(to: .main, forMode: .common)
    Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.beat() }
  }
  func scan(_ data: Data) {
    guard let t = try? JSONDecoder().decode(Ticket.self, from: data),
      Data(base64Encoded: t.pin)?.count == 32, Data(base64Encoded: t.secret)?.count == 32
    else {
      notice = "QRを確認してください"
      return
    }
    stop()
    ticket = t
    registering = true
    started = now
    start()
  }
  func start() {
    active = true
    guard let t = ticket, browser == nil else { return }
    name = t.name
    notice = "接続中…"
    let b = NWBrowser(for: .bonjour(type: service, domain: nil), using: .tcp)
    browser = b
    b.browseResultsChangedHandler = { [weak self] _, _ in self?.connect() }
    b.stateUpdateHandler = { [weak self] state in
      if case .waiting = state { self?.notice = "LANの許可を確認してください" }
    }
    b.start(queue: .main)
  }
  func stop() {
    active = false
    reset()
    browser?.cancel()
    browser = nil
    link?.close()
  }
  func connect() {
    guard active, link == nil, let t = ticket,
      let result = browser?.browseResults.first(where: {
        if case .service(let n, _, _, _) = $0.endpoint {
          return n == "MacRemote-" + t.pin.prefix(16)
        }
        return false
      })
    else { return }
    let l = RemoteCore.Link(NWConnection(to: result.endpoint, using: parameters(pin: t.pin)))
    link = l
    number = 0
    l.ready = { [weak self, weak l] in
      if self?.registering == true { self?.notice = "Macで承認してください" }
      l?.send(.hello(t.secret, UIDevice.current.name))
    }
    l.closed = { [weak self, weak l] in
      guard let self, self.link === l else { return }
      self.link = nil
      self.online = false
      self.movie = ""
      self.items = []
      self.sound = Sound()
      self.delta = nil
      self.epoch += 1
      self.notice = self.registering ? "登録をやり直してください" : "再接続中…"
      if self.registering {
        self.registering = false
        self.ticket = Vault.read("host")
        self.browser?.cancel()
        self.browser = nil
      }
    }
    l.receive = { [weak self, weak l] packet in
      guard let self, self.link === l else { return }
      switch packet {
      case .clicked(let right): if self.online { feel(right ? .heavy : .rigid) }
      case .registered(let key):
        var saved = t
        saved.secret = key
        guard self.registering, Vault.save("host", saved) else {
          l?.close()
          return
        }
        self.ticket = saved
        self.registering = false
      case .status(let name, let ok):
        self.name = name
        self.notice = ok ? "" : "Macの操作許可・停止を確認"
        if self.online != ok {
          self.online = ok
          self.delta = nil
          self.epoch += 1
          if ok { self.highlight() }
        }
      case .library(let items, let sound):
        self.items = items.sorted { $0.name < $1.name }
        self.sound = sound
      case .sound(let s): self.sound = s
      case .movie(let title, let fine, let hint):
        self.movie = title
        self.fine = fine
        self.hint = hint
      default: l?.close()
      }
    }
    l.start()
  }
  func beat() {
    guard active else { return }
    if registering && now - started > 95 {
      stop()
      registering = false
      ticket = Vault.read("host")
      notice = "登録期限が切れました"
      return
    }
    guard let link else { return connect() }
    if now - link.seen > (registering ? 95 : 3) {
      link.close()
    } else if !registering && link.connection.state == .ready {
      write(nil)
    }
  }
  func write(_ a: Action?) {
    number += 1
    link?.send(.input(number, a))
  }
  @objc func flush() {
    if let a = delta {
      delta = nil
      if online { write(a) }
    }
  }
  func send(_ a: Action) {
    guard online else { return }
    switch (delta, a) {
    case (.move(let x, let y), .move(let u, let v)): delta = .move(x + u, y + v)
    case (.scroll(let x, let y), .scroll(let u, let v)): delta = .scroll(x + u, y + v)
    case (_, .move), (_, .scroll):
      flush()
      delta = a
    default:
      flush()
      write(a)
    }
  }
  func reset() {
    delta = nil
    send(.reset)
    epoch += 1
    movie = ""
    hint = ""
  }
  func highlight() { send(.highlight(UserDefaults.standard.integer(forKey: "ring"))) }
}
