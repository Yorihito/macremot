import CoreGraphics
import Foundation

public enum Action: Codable, Equatable {
  case touch
  case move(Double, Double)
  case scroll(Double, Double)
  case left, right, down, up, reset
  case highlight(Int)
  case apps
  case launch(String)
  case volume(UInt32, Float)
  case mute(UInt32)
  case output(UInt32)
  case video, toggle
  case step(Int, Bool)
}
public enum Cue: Equatable {
  case ready
  case send(Action)
}
public enum Phase { case tap, moving, pair, scroll, armed, drag, cancelled, idle }
public struct Pad {
  public init() {}
  public private(set) var phase = Phase.idle
  public var radius = 6.0, duration = 0.2, gap = 0.08, speed = 1.0, direction = 1.0
  public var taps = true
  private var origin = [Int: CGPoint](), points = [Int: CGPoint]()
  private var start = 0.0, last = 0.0
  public mutating func begin(_ id: Int, _ p: CGPoint, _ t: Double) -> [Cue] {
    if points.isEmpty {
      phase = .tap
      start = t
      origin = [:]
    }
    points[id] = p
    origin[id] = p
    last = t
    if origin.count == 1 { return [.send(.touch)] }
    if phase == .drag {
      phase = .cancelled
      return [.send(.up)]
    }
    if points.count > 2 || phase == .cancelled {
      phase = .cancelled
    } else {
      phase = phase == .tap && t - start <= gap && origin.count == 2 ? .pair : .scroll
    }
    return []
  }
  public mutating func arm(_ t: Double) -> [Cue] {
    guard phase == .tap, t - start >= 0.35 else { return [] }
    phase = .armed
    return [.ready]
  }
  public mutating func move(_ id: Int, _ p: CGPoint, _ t: Double) -> [Cue] {
    guard let old = points[id], let o = origin[id] else { return [] }
    points[id] = p
    let dx = p.x - old.x
    let dy = p.y - old.y
    let d = hypot(dx, dy)
    guard d > 0 else { return [] }
    let dt = max(1 / 240, t - last)
    last = t
    if phase == .tap || phase == .pair || phase == .armed {
      guard hypot(p.x - o.x, p.y - o.y) > radius else { return [] }
      let armed = phase == .armed
      phase = armed ? .drag : points.count == 2 ? .scroll : .moving
      // Consume the dead zone even when a single sample crosses it.
      let fraction = min(1, (hypot(p.x - o.x, p.y - o.y) - radius) / d)
      return (armed ? [.send(.down)] : []) + delta(dx * fraction, dy * fraction, dt)
    }
    return delta(dx, dy, dt)
  }
  private func delta(_ x: Double, _ y: Double, _ dt: Double) -> [Cue] {
    if phase == .scroll { return [.send(.scroll(x * direction / 2, y * direction / 2))] }
    guard phase == .moving || phase == .drag else { return [] }
    let factor = speed * (0.7 + min(3.8, hypot(x, y) / dt / 400))
    return [.send(.move(x * factor, y * factor))]
  }
  public mutating func end(_ id: Int, _ p: CGPoint, _ t: Double) -> [Cue] {
    guard points[id] != nil else { return [] }
    var result = move(id, p, t)
    points[id] = nil
    if !points.isEmpty {
      if phase == .scroll { phase = .moving }
      last = t
      return result
    }
    if phase == .drag { result.append(.send(.up)) }
    if taps && t - start <= duration && (phase == .tap || phase == .pair) {
      result.append(.send(phase == .tap ? .left : .right))
    }
    phase = .idle
    return result
  }
  public mutating func cancel() -> [Cue] {
    let drag = phase == .drag
    phase = .cancelled
    points = [:]
    origin = [:]
    return drag ? [.send(.up)] : []
  }
}
public struct Jog {
  public init() {}
  private var previous: Double?, remainder = 0.0
  public mutating func turn(_ angle: Double, ticks: Int) -> Int {
    defer { previous = angle }
    guard let previous else { return 0 }
    let diff = angle - previous
    remainder += atan2(sin(diff), cos(diff)) * Double(ticks) / (2 * Double.pi)
    let n = Int(remainder.rounded(.towardZero))
    remainder -= Double(n)
    return n
  }
  public mutating func stop() {
    previous = nil
    remainder = 0
  }
}

// Poll only while the video screen is waiting for a target. A retry
// always probes the foreground player and never replays a user action.
public struct VideoDiscovery {
  public init() {}
  public private(set) var watching = false
  private var nextCheck = 0.0
  public mutating func start() {
    watching = true
    nextCheck = 0
  }
  public mutating func stop() { watching = false }
  public mutating func poll(
    at now: Double, online: Bool, hasTarget: Bool,
    requests: inout JogRequests
  ) -> Action? {
    guard watching, online, !hasTarget, now >= nextCheck,
      requests.begin(.video, at: now)
    else { return nil }
    nextCheck = now + 0.9
    return .video
  }
}

// Only one video command may be outstanding. Never queue extra key presses.
public struct JogRequests {
  public init() {}
  private var pending: Action?
  private var sentAt = -Double.infinity
  private var lastStep = -Double.infinity
  public mutating func begin(_ action: Action, at time: Double) -> Bool {
    guard pending == nil else { return false }
    switch action {
    case .step(let direction, _):
      guard abs(Double(direction)) == 1, time - lastStep >= 0.10 else { return false }
      lastStep = time
    case .video, .toggle: break
    default: return false
    }
    pending = action
    sentAt = time
    return true
  }
  public mutating func finish(accepted: Bool) -> Bool {
    defer { pending = nil }
    if case .step = pending { return accepted }
    return false
  }
  public func expired(at time: Double) -> Bool { pending != nil && time - sentAt > 2.5 }
}
public struct Clicks {
  public init() {}
  private var last: Double = -.infinity, point = CGPoint.zero
  public mutating func count(_ now: Double, _ p: CGPoint, interval: Double) -> Int64 {
    if now - last <= interval && hypot(p.x - point.x, p.y - point.y) < 4 {
      last = -.infinity
      return 2
    }
    last = now
    point = p
    return 1
  }
}
public struct Gate {
  public init() {}
  private var next: UInt64 = 1
  private var held = false
  public mutating func accept(
    _ n: UInt64, _ a: Action?, authenticated: Bool, allowed: Bool, sink: (Action) -> Void
  ) -> Bool {
    guard authenticated, allowed, n == next else { return false }
    next += 1
    if let a {
      if a == .down {
        guard !held else { return false }
        held = true
      }
      if a == .up {
        guard held else { return false }
        held = false
      }
      if held && (a == .left || a == .right) { return false }
      if a == .reset { release(sink) }
      sink(a)
    }
    return true
  }
  public mutating func release(_ sink: (Action) -> Void) {
    if held {
      held = false
      sink(.up)
    }
  }
}
public func canControl(_ expected: String, front: String, focused: Bool, editing: Bool) -> Bool {
  !expected.isEmpty && expected == front && focused && !editing
}
