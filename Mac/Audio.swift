import AppKit
import AudioToolbox
import CoreAudio
import RemoteCore

func icon(_ path: String) -> Data? {
  let image = NSWorkspace.shared.icon(forFile: path)
  let thumb = NSImage(size: NSSize(width: 48, height: 48))
  thumb.lockFocus()
  image.draw(in: NSRect(x: 0, y: 0, width: 48, height: 48))
  thumb.unlockFocus()
  guard let bytes = thumb.tiffRepresentation else { return nil }
  return NSBitmapImageRep(data: bytes)?.representation(using: .png, properties: [:])
}
func audio(_ action: Action) -> Sound {
  let system = AudioObjectID(kAudioObjectSystemObject)
  let output = kAudioDevicePropertyScopeOutput
  let global = kAudioObjectPropertyScopeGlobal
  func address(_ s: UInt32, _ scope: UInt32) -> AudioObjectPropertyAddress {
    .init(mSelector: s, mScope: scope, mElement: 0)
  }
  func read<T>(_ id: UInt32, _ sel: UInt32, _ scope: UInt32, _ initial: T, writable: Bool = false)
    -> T?
  {
    var a = address(sel, scope)
    var n = UInt32(MemoryLayout<T>.size)
    var v = initial
    var settable = DarwinBoolean(false)
    if writable && (AudioObjectIsPropertySettable(id, &a, &settable) != 0 || !settable.boolValue) {
      return nil
    }
    let result = withUnsafeMutableBytes(of: &v) {
      AudioObjectGetPropertyData(id, &a, 0, nil, &n, $0.baseAddress!)
    }
    return result == 0 ? v : nil
  }
  func write<T>(_ id: UInt32, _ sel: UInt32, _ scope: UInt32, _ v: T) {
    var a = address(sel, scope)
    withUnsafeBytes(of: v) {
      _ = AudioObjectSetPropertyData(id, &a, 0, nil, UInt32($0.count), $0.baseAddress!)
    }
  }
  var result = Sound()
  var a = address(kAudioHardwarePropertyDevices, global)
  var size: UInt32 = 0
  guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == 0 else { return result }
  var ids = [UInt32](repeating: 0, count: Int(size) / 4)
  guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == 0 else { return result }
  for id in ids.prefix(Int(size) / 4) {
    guard read(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, output, UInt32(0)) == 1,
      let raw = read(id, kAudioObjectPropertyName, global, Optional<Unmanaged<CFString>>.none)
        ?? nil
    else { continue }
    result.devices.append(Item(String(id), raw.takeRetainedValue() as String))
  }
  let route = kAudioHardwarePropertyDefaultOutputDevice
  let vol = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
  let mute = kAudioDevicePropertyMute
  if case .output(let id) = action, result.devices.contains(where: { $0.id == String(id) }) {
    write(system, route, global, id)
  }
  let id = read(system, route, global, UInt32(0)) ?? 0
  result.selected = id
  if case .volume(let routeID, let f) = action, routeID == id, (0...1).contains(f),
    read(id, vol, output, Float(0), writable: true) != nil
  {
    write(id, vol, output, f)
  }
  if action == .mute(id), let m = read(id, mute, output, UInt32(0), writable: true) {
    write(id, mute, output, UInt32(m == 0 ? 1 : 0))
  }
  result.volume = read(id, vol, output, Float(0), writable: true)
  result.muted = read(id, mute, output, UInt32(0), writable: true).map { $0 != 0 }
  return result
}
