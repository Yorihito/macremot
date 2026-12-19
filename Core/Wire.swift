import CryptoKit
import Foundation
import Network
import Security

public let service = "_macremote._tcp"
public func token() -> String {
  SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
}
public struct Ticket: Codable {
  public var name: String, pin: String, secret: String
  public init(_ name: String, _ pin: String, _ secret: String) {
    self.name = name
    self.pin = pin
    self.secret = secret
  }
}
public struct Item: Codable, Identifiable {
  public var id: String, name: String, icon: Data?
  public init(_ id: String, _ name: String, _ icon: Data? = nil) {
    self.id = id
    self.name = name
    self.icon = icon
  }
}
public struct Sound: Codable {
  public var devices: [Item] = [], selected: UInt32 = 0, volume: Float?, muted: Bool?
  public init() {}
}
public enum Packet: Codable {
  case clicked(Bool)
  case hello(String, String)
  case registered(String)
  case status(String, Bool)
  case input(UInt64, Action?)
  case library([Item], Sound)
  case sound(Sound)
  case movie(String, Bool, String)
}
public enum Vault {
  static func query(_ key: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "MacRemote.v1",
      kSecAttrAccount as String: key,
    ]
  }
  public static func read<T: Decodable>(_ key: String) -> T? {
    var q = query(key)
    q[kSecReturnData as String] = true
    var value: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &value) == errSecSuccess, let data = value as? Data
    else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
  }
  public static func save<T: Encodable>(_ key: String, _ value: T) -> Bool {
    guard let data = try? JSONEncoder().encode(value) else { return false }
    var q = query(key)
    let attrs = [
      kSecValueData as String: data as Any,
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let s = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
    if s != errSecItemNotFound { return s == errSecSuccess }
    q.merge(attrs) { _, new in new }
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }
}
public func fingerprint(_ cert: SecCertificate) -> String {
  Data(SHA256.hash(data: SecCertificateCopyData(cert) as Data)).base64EncodedString()
}
public func parameters(identity: SecIdentity? = nil, pin: String = "") -> NWParameters {
  let tls = NWProtocolTLS.Options()
  let tcp = NWProtocolTCP.Options()
  tcp.noDelay = true
  let opts = tls.securityProtocolOptions
  sec_protocol_options_set_min_tls_protocol_version(opts, .TLSv13)
  if let identity {
    sec_protocol_options_set_local_identity(opts, sec_identity_create(identity)!)
  } else {
    sec_protocol_options_set_verify_block(
      opts,
      { _, trust, done in
        let t = sec_trust_copy_ref(trust).takeRetainedValue()
        guard let chain = SecTrustCopyCertificateChain(t) as? [SecCertificate],
          let leaf = chain.first
        else { return done(false) }
        done(fingerprint(leaf) == pin)
      }, .global())
  }
  return NWParameters(tls: tls, tcp: tcp)
}
public final class Link {
  public let connection: NWConnection
  public var receive: (Packet) -> Void = { _ in }, closed: () -> Void = {}, ready: () -> Void = {}
  public var seen = ProcessInfo.processInfo.systemUptime
  private var ended = false, pending = 0
  public init(_ c: NWConnection) { connection = c }
  public func start() {
    connection.stateUpdateHandler = { [weak self] state in
      guard let self else { return }
      switch state {
      case .ready:
        self.ready()
        self.read(4, true)
      case .failed, .cancelled, .waiting: self.close()
      default: break
      }
    }
    connection.start(queue: .main)
  }
  public func close() {
    guard !ended else { return }
    ended = true
    connection.cancel()
    closed()
  }
  public func send(_ packet: Packet) {
    guard !ended, pending < 64, let data = try? JSONEncoder().encode(packet),
      data.count <= 2_000_000
    else { return close() }
    var size = UInt32(data.count).bigEndian
    pending += 1
    connection.send(
      content: Data(bytes: &size, count: 4) + data,
      completion: .contentProcessed { [weak self] e in
        self?.pending -= 1
        if e != nil { self?.close() }
      })
  }
  private func read(_ count: Int, _ header: Bool) {
    connection.receive(minimumIncompleteLength: count, maximumLength: count) {
      [weak self] data, _, _, _ in
      guard let self, !self.ended else { return }
      guard let data, data.count == count else { return self.close() }
      if header {
        let size = data.reduce(0) { $0 * 256 + Int($1) }
        guard size > 0, size <= 2_000_000 else { return self.close() }
        self.read(size, false)
      } else {
        guard let p = try? JSONDecoder().decode(Packet.self, from: data) else {
          return self.close()
        }
        self.seen = ProcessInfo.processInfo.systemUptime
        self.receive(p)
        if !self.ended { self.read(4, true) }
      }
    }
  }
}

public struct Invitation {
  private var secret: String?
  private var expires = 0.0
  public init() {}
  public mutating func issue(at now: Double) -> String {
    let key = token()
    secret = key
    expires = now + 90
    return key
  }
  public func expired(at now: Double) -> Bool { now >= expires }
  public mutating func consume(_ key: String, at now: Double) -> Bool {
    guard !expired(at: now), secret == key else { return false }
    secret = nil
    return true
  }
}
