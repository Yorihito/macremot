import AVFoundation
import RemoteCore
import SwiftUI
import VisionKit

func feel(_ kind: UIImpactFeedbackGenerator.FeedbackStyle) {
  let strength = UserDefaults.standard.integer(forKey: "feedback")
  guard strength > 0 else { return }
  UIImpactFeedbackGenerator(style: kind).impactOccurred(
    intensity: [0, 0.35, 0.7, 1][min(3, strength)])
}
struct Surface: UIViewRepresentable {
  let client: Client
  func makeUIView(context: Context) -> TouchView {
    let v = TouchView()
    v.client = client
    v.isMultipleTouchEnabled = true
    let d = UserDefaults.standard
    v.pad.taps = d.bool(forKey: "taps")
    v.pad.speed = d.double(forKey: "speed")
    v.pad.direction = d.bool(forKey: "invert") ? -1 : 1
    v.pad.radius = d.double(forKey: "radius")
    v.pad.duration = d.double(forKey: "duration")
    v.pad.gap = d.double(forKey: "gap")
    return v
  }
  func updateUIView(_ uiView: TouchView, context: Context) {}
}
final class TouchView: UIView {
  weak var client: Client?
  var pad = Pad(), ids = [ObjectIdentifier: Int](), serial = 0
  func emit(_ cues: [Cue]) {
    guard window != nil, let client, client.online else { return }
    for cue in cues {
      switch cue {
      case .ready: feel(.light)
      case .send(let a): client.send(a)
      }
    }
  }
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
    for t in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
      serial += 1
      ids[ObjectIdentifier(t)] = serial
      emit(pad.begin(serial, t.location(in: self), t.timestamp))
      let id = serial
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
        guard let self, self.serial == id else { return }
        self.emit(self.pad.arm(ProcessInfo.processInfo.systemUptime))
      }
    }
  }
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
    for t in touches {
      if let i = ids[ObjectIdentifier(t)] {
        for s in event?.coalescedTouches(for: t) ?? [t] {
          emit(pad.move(i, s.location(in: self), s.timestamp))
        }
      }
    }
  }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
    for t in touches {
      if let i = ids.removeValue(forKey: ObjectIdentifier(t)) {
        emit(pad.end(i, t.location(in: self), t.timestamp))
      }
    }
  }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
    ids = [:]
    emit(pad.cancel())
  }
}
struct ClickButton: UIViewRepresentable {
  let right: Bool
  let press: () -> Void
  func makeUIView(context: Context) -> UIButton {
    let b = UIButton(type: .system)
    b.setImage(
      UIImage(
        systemName: right ? "computermouse.fill" : "computermouse",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 24)), for: .normal)
    b.accessibilityLabel = right ? "右クリック" : "左クリック"
    b.tintColor = .label
    b.addAction(UIAction { _ in press() }, for: .touchUpInside)
    b.addAction(UIAction { [weak b] _ in b?.cancelTracking(with: nil) }, for: .touchDragExit)
    return b
  }
  func updateUIView(_ b: UIButton, context: Context) {}
}
struct Scanner: UIViewControllerRepresentable {
  let done: (Data?) -> Void
  func makeCoordinator() -> Delegate { Delegate(done) }
  func makeUIViewController(context: Context) -> DataScannerViewController {
    let scanner = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], recognizesMultipleItems: false)
    scanner.delegate = context.coordinator
    DispatchQueue.main.async { do { try scanner.startScanning() } catch { done(nil) } }
    return scanner
  }
  func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
  final class Delegate: NSObject, DataScannerViewControllerDelegate {
    let done: (Data?) -> Void
    init(_ done: @escaping (Data?) -> Void) { self.done = done }
    func dataScanner(
      _ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
      allItems: [RecognizedItem]
    ) {
      for i in addedItems {
        if case .barcode(let b) = i, let s = b.payloadStringValue {
          scanner.stopScanning()
          done(Data(s.utf8))
          return
        }
      }
    }
  }
}
