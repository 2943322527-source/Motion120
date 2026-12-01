import SwiftUI
import UIKit
import QuartzCore
import ReplayKit

@main
struct Motion120App: App {
    var body: some Scene {
        WindowGroup { LabView() }
    }
}

// CADisplayLink callbacks are a local measurement, not a panel refresh-rate sensor.
final class FrameProbe: NSObject, ObservableObject {
    @Published private(set) var hz = 0.0
    @Published private(set) var p95 = 0.0
    @Published private(set) var samples = 0
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var start: CFTimeInterval = 0
    private var intervals: [Double] = []

    func begin(fixed: Bool) {
        stop()
        let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
        if fixed {
            display.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        }
        display.add(to: .main, forMode: .common)
        link = display
    }
    func stop() {
        link?.invalidate()
        link = nil
        last = 0; start = 0; intervals.removeAll(keepingCapacity: true)
        hz = 0; p95 = 0; samples = 0
    }
    @objc private func tick(_ sender: CADisplayLink) {
        let now = sender.timestamp
        guard last > 0 else { last = now; start = now; return }
        let dt = now - last
        last = now
        guard dt > 0, dt < 1 else { start = now; intervals.removeAll(keepingCapacity: true); return }
        intervals.append(dt)
        if now - start >= 1, !intervals.isEmpty {
            let sorted = intervals.sorted()
            hz = Double(sorted.count) / sorted.reduce(0, +)
            let rank = max(0, Int(ceil(Double(sorted.count) * 0.95)) - 1)
            p95 = sorted[rank] * 1000
            samples = sorted.count
            start = now
            intervals.removeAll(keepingCapacity: true)
        }
    }
}

func embeddedBroadcastID() -> String? {
    guard let dir = Bundle.main.builtInPlugInsURL,
          let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
    for url in urls where url.pathExtension == "appex" {
        if let bundle = Bundle(url: url),
           let ext = bundle.infoDictionary?["NSExtension"] as? [String: Any],
           ext["NSExtensionPointIdentifier"] as? String == "com.apple.broadcast-services-upload" {
            return bundle.bundleIdentifier
        }
    }
    return nil
}

struct BroadcastPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: .zero)
        picker.preferredExtension = embeddedBroadcastID()
        picker.tintColor = .label
        picker.showsMicrophoneButton = false
        return picker
    }
    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}

struct LabView: View {
    @StateObject private var probe = FrameProbe()
    @State private var fixed = false
    @State private var measuring = false
    @State private var captured = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("实验版 0.2 · 非越狱").font(.subheadline).foregroundStyle(.secondary)
                    GroupBox("A · 本应用帧率测试") {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("请求 120 / 120 / 120 Hz", isOn: $fixed)
                                .onChange(of: fixed) { value in if measuring { probe.begin(fixed: value) } }
                            Button(measuring ? "停止测量" : "开始测量") {
                                measuring.toggle()
                                if measuring { probe.begin(fixed: fixed) } else { probe.stop() }
                            }.buttonStyle(.borderedProminent)
                            Text("回调频率：\(probe.hz, specifier: "%.1f") Hz")
                            Text("P95 回调间隔：\(probe.p95, specifier: "%.2f") ms")
                            Text("最近窗口间隔样本：\(probe.samples)")
                            Text("仅测本应用 CADisplayLink 回调，不是屏幕物理刷新率，也不是其他 App 的帧率。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    GroupBox("B · 无画中画全局实验") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("扩展标识：\(embeddedBroadcastID() ?? "未发现内嵌广播扩展")")
                                .font(.footnote).textSelection(.enabled)
                            Text(captured ? "系统报告：屏幕正在被捕获（不一定来自本工具）" : "系统报告：未检测到屏幕捕获")
                            HStack {
                                Text("点击右侧系统广播按钮")
                                Spacer()
                                BroadcastPicker().frame(width: 60, height: 60)
                                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                            }
                            Text("若按钮不可见，打开控制中心，长按录屏按钮，选择 Motion120 轻量捕获。若列表没有该项，请检查签名时是否保留扩展。")
                            Text("启动后返回桌面或其他 App 测试。通过控制中心的屏幕广播按钮停止。系统会显示捕获提示。")
                            Text("扩展直接丢弃每个视频和音频缓冲区，不编码、不存储、不发送。系统仍有捕获开销；不保证全局高刷。")
                        }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    NewCaptureSection()
                    Text("滑动测试区").font(.headline)
                    LazyVStack(spacing: 8) {
                        ForEach(0..<100) { index in
                            HStack {
                                Text(String(format: "%03d", index + 1)).monospacedDigit().font(.headline)
                                Spacer()
                                Text("Motion120 测试行").foregroundStyle(.secondary)
                            }.padding(14).frame(maxWidth: .infinity)
                                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }.padding()
            }.navigationTitle("Motion120")
        }.onAppear { captured = UIScreen.main.isCaptured }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            captured = UIScreen.main.isCaptured
        }.onChange(of: phase) { value in
            if value == .active { captured = UIScreen.main.isCaptured }
            if value != .active { measuring = false; probe.stop() }
        }.onDisappear { probe.stop(); measuring = false }
    }
}
