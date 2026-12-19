import Network
import Security
import XCTest

@testable import RemoteCore

final class RemoteTests: XCTestCase {
  var pad = Pad()
  var events = [Cue]()
  func begin(_ i: Int = 1, _ t: Double = 0) { events += pad.begin(i, .zero, t) }
  func move(_ i: Int, _ x: Double, _ t: Double = 0.1) {
    events += pad.move(i, CGPoint(x: x, y: 0), t)
  }
  func end(_ i: Int = 1, _ t: Double = 0.16) { events += pad.end(i, .zero, t) }
  var clicks: [Cue] { events.filter { $0 == .send(.left) || $0 == .send(.right) } }
  func testReturn() {
    begin()
    move(1, 7)
    move(1, 0)
    end()
    XCTAssertTrue(clicks.isEmpty)
  }
  func testLate() {
    begin()
    begin(2, 0.09)
    end(2)
    end()
    XCTAssertTrue(clicks.isEmpty)
  }
  func testScroll() {
    begin()
    begin(2)
    move(2, 10)
    end(2)
    move(1, 20)
    end()
    XCTAssertTrue(clicks.isEmpty)
  }
  func testLong() {
    begin()
    events += pad.arm(0.36)
    end(1, 0.5)
    XCTAssertEqual(events, [.send(.touch), .ready])
  }
  func testCancel() {
    begin()
    events += pad.cancel()
    end()
    XCTAssertTrue(clicks.isEmpty)
  }
  func testTap() {
    begin()
    move(1, 5)
    end()
    XCTAssertEqual(events, [.send(.touch), .send(.left)])
  }
  func testRight() {
    begin()
    begin(2, 0.05)
    end()
    XCTAssertTrue(clicks.isEmpty)
    end(2)
    XCTAssertEqual(clicks, [.send(.right)])
  }
  func testDisabled() {
    pad.taps = false
    begin()
    end()
    begin()
    begin(2)
    end()
    end(2)
    XCTAssertTrue(clicks.isEmpty)
  }
  func testDouble() {
    begin()
    end()
    begin(1, 0.2)
    end(1, 0.3)
    XCTAssertEqual(clicks, [.send(.left), .send(.left)])
    var counter = Clicks()
    XCTAssertEqual([0.1, 0.3, 0.9].map { counter.count($0, .zero, interval: 0.4) }, [1, 2, 1])
  }
  func testDragDisconnect() {
    begin()
    events += pad.arm(0.36)
    move(1, 10, 0.4)
    XCTAssertEqual(events[2], .send(.down))
    var g = Gate()
    var out = [Action]()
    XCTAssertTrue(g.accept(1, .down, authenticated: true, allowed: true) { out.append($0) })
    g.release { out.append($0) }
    g.release { out.append($0) }
    XCTAssertEqual(out, [.down, .up])
  }
  func testOrderAndReconnect() {
    var g = Gate()
    var out = [Action]()
    for n: UInt64 in [1, 1, 3, 2] {
      _ = g.accept(n, .left, authenticated: true, allowed: true) { out.append($0) }
    }
    g = Gate()
    XCTAssertFalse(g.accept(2, .left, authenticated: true, allowed: true) { out.append($0) })
    XCTAssertEqual(out, [.left, .left])
  }
  func testDenied() {
    for (registered, permitted) in [(false, true), (true, false)] {
      var g = Gate()
      XCTAssertFalse(
        g.accept(1, .right, authenticated: registered, allowed: permitted) { _ in XCTFail() })
    }
  }
  func testJog() {
    var jog = Jog()
    func degrees(_ value: Double) -> Int { jog.turn(value * .pi / 180, ticks: 24) }
    XCTAssertEqual([170, -174, -176, -173, 169].map(degrees), [0, 1, 0, 0, -1])
    jog.stop()
    XCTAssertEqual(degrees(20), 0)
  }
  func testFocus() {
    XCTAssertTrue(canControl("Safari", front: "Safari", focused: true, editing: false))
    XCTAssertFalse(canControl("Safari", front: "Safari", focused: true, editing: true))
    XCTAssertFalse(canControl("Safari", front: "TV", focused: true, editing: false))
  }
  func testRegistration() {
    var invitation = Invitation()
    let secret = invitation.issue(at: 0)
    XCTAssertFalse(invitation.consume("wrong", at: 2))
    XCTAssertTrue(invitation.consume(secret, at: 3))
    XCTAssertFalse(invitation.consume(secret, at: 4))
    let replacement = invitation.issue(at: 10)
    XCTAssertFalse(invitation.consume(replacement, at: 100))
  }
  func testWire() throws {
    let packet = Packet.input(3, .move(0.1, -4))
    let data = try JSONEncoder().encode(packet)
    guard case .input(3, .move(0.1, -4)) = try JSONDecoder().decode(Packet.self, from: data) else {
      return XCTFail()
    }
  }
  func testLocalTLS() throws {
    let attrs: [CFString: Any] = [
      kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256,
    ]
    let key = try XCTUnwrap(SecKeyCreateRandomKey(attrs as CFDictionary, nil))
    let (id, bytes) = try XCTUnwrap(serverIdentity(key))
    let hash = fingerprint(try XCTUnwrap(SecCertificateCreateWithData(nil, bytes as CFData)))
    let params = parameters(identity: id)
    params.requiredInterfaceType = .loopback
    let server = try NWListener(using: params)
    let ready = expectation(description: "listen")
    server.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
    var peers = [Link]()
    var received = 0
    server.newConnectionHandler = { connection in
      let peer = Link(connection)
      peers.append(peer)
      peer.receive = { packet in
        if case .hello("test", "test") = packet {
          received += 1
          peer.send(.status("test", true))
        }
      }
      peer.start()
    }
    server.start(queue: .main)
    defer {
      server.cancel()
      peers.forEach { $0.close() }
    }
    wait(for: [ready], timeout: 4)
    let port = try XCTUnwrap(server.port)
    for pin in [hash, token()] {
      let done = expectation(description: "verify")
      let client = Link(NWConnection(host: "127.0.0.1", port: port, using: parameters(pin: pin)))
      client.ready = { [weak client] in client?.send(.hello("test", "test")) }
      client.receive = {
        if case .status("test", true) = $0 {
          XCTAssertEqual(pin, hash)
          done.fulfill()
        }
      }
      client.closed = { if pin != hash { done.fulfill() } }
      client.start()
      wait(for: [done], timeout: 5)
      client.close()
    }
    XCTAssertEqual(received, 1)
  }
}
