import AppKit
import RemoteCore

final class Pointer {
  private let panel = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private var timer: Timer?, pressed = false, clicks = Clicks(), residue = CGPoint.zero
  var size = 48
  private var ringSize = 0
  private var lastMove = 0.0, position = CGPoint.zero
  init() {
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.ignoresMouseEvents = true
    panel.level = .screenSaver
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary,
    ]
    panel.hidesOnDeactivate = false
    panel.hasShadow = false
  }
  func hide() {
    timer?.invalidate()
    panel.orderOut(nil)
  }
  func show(_ point: CGPoint) {
    guard size > 0, let main = NSScreen.screens.first else { return }
    timer?.invalidate()
    let d = CGFloat(size)
    panel.setFrame(
      CGRect(x: point.x - d / 2, y: main.frame.maxY - point.y - d / 2, width: d, height: d),
      display: false)
    if panel.contentView?.layer?.sublayers?.count != 2 || ringSize != size {
      ringSize = size
      let view = NSView(frame: CGRect(x: 0, y: 0, width: d, height: d))
      view.wantsLayer = true
      for inset in [0.0, 2.0] {
        let layer = CALayer()
        layer.frame = view.bounds.insetBy(dx: inset, dy: inset)
        layer.cornerRadius = layer.frame.width / 2
        layer.borderWidth = 2
        layer.borderColor = (inset == 0 ? NSColor.black : .white).cgColor
        view.layer?.addSublayer(layer)
      }
      panel.contentView = view
    }
    panel.alphaValue = 1
    if !panel.isVisible { panel.orderFrontRegardless() }
    timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
      self?.panel.animator().alphaValue = 0
    }
  }
  func apply(_ action: Action) {
    guard var p = CGEvent(source: nil)?.location else { return }
    let time = ProcessInfo.processInfo.systemUptime
    if time - lastMove < 0.08 { p = position }
    func post(_ kind: CGEventType, _ button: CGMouseButton = .left, _ count: Int64 = 1) {
      let e = CGEvent(
        mouseEventSource: nil, mouseType: kind, mouseCursorPosition: p, mouseButton: button)
      e?.setIntegerValueField(.mouseEventClickState, value: count)
      e?.post(tap: .cghidEventTap)
    }
    switch action {
    case .touch: show(p)
    case .move(let x, let y):
      guard abs(x) < 10000, abs(y) < 10000 else { return }
      p.x += x
      p.y += y
      let frames = NSScreen.screens.map {
        CGDisplayBounds(
          ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value)
      }
      if let nearest = frames.map({
        CGPoint(x: min(max(p.x, $0.minX), $0.maxX - 1), y: min(max(p.y, $0.minY), $0.maxY - 1))
      }).min(by: { hypot($0.x - p.x, $0.y - p.y) < hypot($1.x - p.x, $1.y - p.y) }) {
        p = nearest
      }
      position = p
      lastMove = time
      post(pressed ? .leftMouseDragged : .mouseMoved)
      show(p)
    case .left:
      let count = clicks.count(
        ProcessInfo.processInfo.systemUptime, p, interval: NSEvent.doubleClickInterval)
      post(.leftMouseDown, .left, count)
      post(.leftMouseUp, .left, count)
    case .right:
      clicks = Clicks()
      post(.rightMouseDown, .right)
      post(.rightMouseUp, .right)
    case .down:
      clicks = Clicks()
      pressed = true
      post(.leftMouseDown)
    case .up:
      if pressed { post(.leftMouseUp) }
      pressed = false
    case .scroll(let x, let y):
      guard abs(x) < 10000, abs(y) < 10000 else { return }
      residue.x += x
      residue.y += y
      let v = Int32(residue.y)
      let h = Int32(residue.x)
      residue.x -= Double(h)
      residue.y -= Double(v)
      CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: v, wheel2: h, wheel3: 0)?
        .post(tap: .cghidEventTap)
    case .highlight(let n):
      size = (32...96).contains(n) ? n : 0
      if size == 0 { hide() }
    case .reset:
      lastMove = 0
      hide()
      clicks = Clicks()
      residue = .zero
    default: break
    }
  }
}
