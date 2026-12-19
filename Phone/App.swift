import AVFoundation
import RemoteCore
import SwiftUI
import VisionKit

@main struct RemoteApp: App {
  @StateObject var client = Client()
  init() {
    UserDefaults.standard.register(defaults: [
      "ring": 48, "speed": 1.0, "radius": 6.0, "duration": 0.2, "gap": 0.08, "feedback": 2,
      "taps": true, "ticks": 24,
    ])
  }
  var body: some Scene { WindowGroup { Home().environmentObject(client) } }
}
struct Home: View {
  @EnvironmentObject var c: Client
  @Environment(\.scenePhase) var phase
  @Environment(\.colorScheme) var theme
  @State var tab = 0
  @State var settings = false
  @State var scanning = false
  let labels = ["パッド", "動画", "アプリ"],
    icons = ["rectangle.and.hand.point.up.left", "dial.medium", "square.grid.2x2"]
  var tint: Color {
    theme == .dark
      ? Color(red: 0.66, green: 0.85, blue: 1) : Color(red: 0.08, green: 0.36, blue: 0.62)
  }
  func refresh() { if tab == 1 { c.send(.video) } else if tab == 2 { c.send(.apps) } }
  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Circle().fill(c.online ? tint : .secondary).frame(width: 8, height: 8)
        Text(c.name).font(.headline).lineLimit(1)
        Spacer()
        Button {
          c.reset()
          settings = true
        } label: {
          Image(systemName: "gearshape").frame(width: 48, height: 48)
        }.accessibilityLabel("設定")
      }
      Group {
        if tab == 0 { pad } else if tab == 1 { Dial(back: { tab = 0 }) } else { Library() }
      }.id(c.epoch).disabled(!c.online).overlay {
        if !c.online {
          VStack(spacing: 14) {
            Text(c.notice).font(.callout)
            Button("登録用QRを読む") {
              AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                  if ok && DataScannerViewController.isSupported
                    && DataScannerViewController.isAvailable
                  {
                    scanning = true
                  } else {
                    c.notice = "カメラの許可と対応機種を確認してください"
                  }
                }
              }
            }.buttonStyle(.borderedProminent).foregroundStyle(theme == .dark ? Color.black : .white)
          }.padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
      }
      HStack {
        ForEach(0..<3, id: \.self) { i in
          Button {
            tab = i
          } label: {
            VStack(spacing: 5) {
              Image(systemName: icons[i]).font(.title3)
              Text(labels[i]).font(.caption)
            }.frame(maxWidth: .infinity, minHeight: 58).contentShape(Rectangle())
          }
          .foregroundStyle(tab == i ? tint : Color.secondary).accessibilityAddTraits(
            tab == i ? .isSelected : [])
        }
      }
    }.padding(.horizontal, 16).background(theme == .dark ? Color(white: 0.075) : Color(white: 0.94))
      .tint(tint)
      .onChange(of: tab) {
        c.reset()
        refresh()
      }
      .onChange(of: c.online) { if c.online { tab = 0 } }
      .onChange(of: phase, initial: true) { if phase == .active { c.start() } else { c.stop() } }
      .sheet(
        isPresented: $settings,
        onDismiss: {
          c.reset()
          c.highlight()
          refresh()
        }
      ) { Preferences() }
      .sheet(isPresented: $scanning) {
        Scanner { data in
          scanning = false
          if let data { c.scan(data) } else { c.notice = "QRを読み取れません" }
        }.overlay(alignment: .bottom) {
          Button("閉じる") { scanning = false }.buttonStyle(.borderedProminent).padding()
        }
      }
  }
  var pad: some View {
    GeometryReader { g in
      VStack(spacing: 10) {
        Surface(client: c).background(
          theme == .dark ? Color(white: 0.145) : .white, in: RoundedRectangle(cornerRadius: 24))
        HStack(spacing: 8) {
          ForEach([false, true], id: \.self) { right in
            ClickButton(right: right) {
              guard c.online else { return }
              c.send(right ? .right : .left)
            }
            .frame(
              width: (g.size.width - 8) * (right ? 0.38 : 0.62),
              height: min(90, g.size.height * 0.16)
            )
            .background(Color.primary.opacity(0.15), in: RoundedRectangle(cornerRadius: 18))
          }
        }
      }
    }
  }
}
struct Dial: View {
  @EnvironmentObject var c: Client
  let back: () -> Void
  @AppStorage("ticks") var ticks = 24
  @State var precise = true
  @State var jog = Jog()
  @State var rotating = false
  @State var interrupted = false
  @State var total = 0
  @State var index = 0
  var fine: Bool { c.fine && precise }
  var unit: String { fine ? c.movie == "YouTube" ? "コマ" : "秒" : "秒" }
  func turn(_ n: Int) {
    guard !interrupted, n != 0, c.online, !c.movie.isEmpty else { return }
    let amount = (!fine && c.movie != "TV") || c.movie == "YouTube" ? n.signum() : n
    c.send(.step(amount, fine))
    feel(.soft)
    total += amount * (fine ? 1 : 10)
    index += n
  }
  var body: some View {
    VStack(spacing: 14) {
      Spacer()
      if c.movie.isEmpty {
        Text(c.hint.isEmpty ? "再生対象を確認中" : c.hint)
        Button("再確認") { c.send(.video) }.frame(minHeight: 44)
        Button("パッドに戻る", action: back).frame(minHeight: 44)
      } else {
        Text(c.movie).font(.title.bold())
        Text("1目盛り ＝ \(fine ? 1 : 10)\(unit)")
        Text("入力量  \(total>0 ? "+" : "")\(total)\(unit)").font(.title2.monospacedDigit())
        if !c.hint.isEmpty { Text(c.hint).font(.caption) }
        Spacer()
        GeometryReader { g in
          let d = g.size.width
          ZStack {
            Circle().stroke(Color.secondary.opacity(0.14), lineWidth: d * 0.21).padding(d * 0.11)
            ForEach(0..<ticks, id: \.self) { i in
              let active = (index % ticks + ticks) % ticks == i
              Capsule().fill(active ? Color(red: 0.43, green: 0.73, blue: 1) : Color.secondary)
                .frame(width: active ? 4 : 2, height: active ? 30 : i % 3 == 0 ? 22 : 13).offset(
                  y: -d * 0.405
                ).rotationEffect(.degrees(Double(i) * 360 / Double(ticks)))
            }
            Circle().fill(.clear).contentShape(Circle()).gesture(
              DragGesture(minimumDistance: 0).onChanged { v in
                let x = v.location.x - d / 2
                let y = v.location.y - d / 2
                guard hypot(v.startLocation.x - d / 2, v.startLocation.y - d / 2) > d * 0.27,
                  hypot(x, y) > d * 0.23
                else {
                  jog.stop()
                  return
                }
                if !rotating {
                  rotating = true
                  total = 0
                }
                turn(jog.turn(atan2(y, x), ticks: ticks))
              }.onEnded { _ in
                jog.stop()
                rotating = false
                interrupted = false
              }
            )
            .accessibilityElement().accessibilityLabel("ジョグ").accessibilityAdjustableAction {
              turn($0 == .increment ? 1 : -1)
            }
            Button {
              c.send(.toggle)
            } label: {
              Image(systemName: "playpause.fill").font(.largeTitle).frame(
                width: d * 0.48, height: d * 0.48
              ).contentShape(Circle())
            }.accessibilityLabel("再生または一時停止").disabled(rotating)
          }
        }.aspectRatio(1, contentMode: .fit)
        if c.fine {
          Picker("単位", selection: $precise) {
            Text("精密").tag(true)
            Text("10秒").tag(false)
          }.pickerStyle(.segmented).frame(maxWidth: 240, minHeight: 44).disabled(rotating).onChange(
            of: precise
          ) { total = 0 }
        }
      }
      Spacer().frame(height: 16)
    }.frame(maxWidth: .infinity).onChange(of: c.movie) {
      rotating = false
      interrupted = false
      jog.stop()
      total = 0
    }.onChange(of: c.fine) {
      if rotating { interrupted = true }
      total = 0
      jog.stop()
    }
  }
}
struct Library: View {
  @EnvironmentObject var c: Client
  var body: some View {
    VStack {
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 86))], spacing: 25) {
          ForEach(c.items) { item in
            Button {
              c.send(.launch(item.id))
            } label: {
              VStack {
                if let data = item.icon, let image = UIImage(data: data) {
                  Image(uiImage: image).resizable().frame(width: 56, height: 56)
                } else {
                  Image(systemName: "app")
                }
                Text(item.name).lineLimit(1).font(.caption)
              }.frame(minHeight: 68)
            }.buttonStyle(.plain)
          }
        }
      }
      if c.items.isEmpty { Text("Macでお気に入りを追加してください").font(.callout) }
      Divider()
      HStack {
        Picker("出力", selection: Binding(get: { c.sound.selected }, set: { c.send(.output($0)) })) {
          ForEach(c.sound.devices) { Text($0.name).tag(UInt32($0.id) ?? 0) }
        }
        Button {
          c.send(.apps)
        } label: {
          Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
        }.accessibilityLabel("更新")
      }
      HStack {
        Button {
          c.send(.mute(c.sound.selected))
        } label: {
          Image(systemName: c.sound.muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill")
            .frame(width: 44, height: 44)
        }.disabled(c.sound.muted == nil).accessibilityLabel("消音")
        Slider(
          value: Binding(
            get: { c.sound.volume ?? 0 }, set: { c.send(.volume(c.sound.selected, $0)) })
        ).disabled(
          c.sound.volume == nil
        ).accessibilityLabel("音量")
      }
      if c.sound.volume == nil { Text("この出力はMac側の音量調整に非対応です").font(.caption) }
    }
  }
}
struct Preferences: View {
  @Environment(\.dismiss) var dismiss
  @AppStorage("speed") var speed = 1.0
  @AppStorage("radius") var radius = 6.0
  @AppStorage("duration") var duration = 0.2
  @AppStorage("gap") var gap = 0.08
  @AppStorage("taps") var taps = true
  @AppStorage("invert") var invert = false
  @AppStorage("ring") var ring = 48
  @AppStorage("feedback") var feedback = 2
  @AppStorage("ticks") var ticks = 24
  var body: some View {
    NavigationStack {
      Form {
        Section("パッド") {
          Text("ポインタ速度")
          Slider(value: $speed, in: 0.3...2.5)
          Toggle("スクロールを反転", isOn: $invert)
          Toggle("タップでクリック", isOn: $taps)
          Stepper("移動許容 \(Int(radius)) pt", value: $radius, in: 2...12)
          Stepper(
            "タップ \(Int((duration*1000).rounded())) ms", value: $duration, in: 0.1...0.3, step: 0.01)
          Stepper(
            "2本指の時間差 \(Int((gap*1000).rounded())) ms", value: $gap, in: 0.04...0.15, step: 0.01)
          Picker("リング", selection: $ring) {
            ForEach([0, 36, 48, 64, 80], id: \.self) { Text($0 == 0 ? "オフ" : "\($0) pt") }
          }
        }
        Section("触感") {
          Picker("強さ", selection: $feedback) {
            ForEach(0..<4, id: \.self) { Text(["オフ", "弱", "標準", "強"][$0]) }
          }.pickerStyle(.segmented)
          Button("左クリックを試す") { feel(.rigid) }
          Button("右クリックを試す") { feel(.heavy) }
          Button("目盛りを試す") { feel(.soft) }
        }
        Stepper("1周 \(ticks) 目盛り", value: $ticks, in: 12...48, step: 6)
      }.navigationTitle("設定").toolbar { Button("完了") { dismiss() } }
    }
  }
}
