import SwiftUI
import UIKit
import QuartzCore
import ReplayKit
import AVFoundation
import Combine

@main
struct Motion120App: App {
    var body: some Scene {
        WindowGroup { LabView() }
    }
}

// CADisplayLink callbacks are a local measurement, not a panel refresh-rate sensor.
final class FrameProbe: NSObject, ObservableObject {
    @Published private(set) var hz = 0.0
    @Published private(set) var p50 = 0.0
    @Published private(set) var p95 = 0.0
    @Published private(set) var p99 = 0.0
    @Published private(set) var samples = 0
    @Published private(set) var slowPercent = 0.0
    @Published private(set) var backgroundReport = "尚未进行后台实验"
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var start: CFTimeInterval = 0
    private var intervals: [Double] = []
    private var backgroundStart: Double?
    private var backgroundCallbacks = 0
    private var lastBackgroundCallback: Double?
    private var observeBackground = false

    func begin(fixed: Bool, backgroundTest: Bool = false) {
        stop()
        observeBackground = backgroundTest
        hz = 0; p50 = 0; p95 = 0; p99 = 0; samples = 0; slowPercent = 0
        if backgroundTest { backgroundReport = "请回桌面 15 秒后再返回；不申请后台保活。" }
        let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
        if fixed {
            display.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        }
        display.add(to: .main, forMode: .common)
        link = display
    }
    func stop() {
        link?.invalidate(); link = nil
        last = 0; start = 0; intervals.removeAll(keepingCapacity: true)
        backgroundStart = nil; observeBackground = false
        // Keep the last complete foreground window visible for comparison.
    }
    func enteredBackground() {
        guard observeBackground, link != nil, backgroundStart == nil else { return }
        backgroundStart = ProcessInfo.processInfo.systemUptime
        backgroundCallbacks = 0; lastBackgroundCallback = nil
        last = 0; intervals.removeAll(keepingCapacity: true)
    }
    @discardableResult func returnedForeground() -> Bool {
        guard let began = backgroundStart else { return false }
        let seconds = ProcessInfo.processInfo.systemUptime - began
        let lastText = lastBackgroundCallback.map { String(format: "最后一次后台回调在离开后 %.2f 秒", $0 - began) } ?? "未收到后台回调"
        backgroundReport = String(format: "后台 %.1f 秒，观察到 %d 次回调；", seconds, backgroundCallbacks) + lastText
        stop()
        return true
    }
    @objc private func tick(_ sender: CADisplayLink) {
        if let began = backgroundStart {
            if UIApplication.shared.applicationState == .background {
                backgroundCallbacks += 1
                lastBackgroundCallback = max(began, ProcessInfo.processInfo.systemUptime)
            }
            return
        }
        guard UIApplication.shared.applicationState == .active else { return }
        // Monotonic wall-clock callback spacing, not panel scan-out timing.
        let now = CACurrentMediaTime()
        guard last > 0 else { last = now; start = now; return }
        let dt = now - last; last = now
        guard dt > 0 else { return }
        intervals.append(dt)
        if now - start >= 2, !intervals.isEmpty {
            let sorted = intervals.sorted()
            hz = Double(sorted.count) / sorted.reduce(0, +)
            func percentile(_ q: Double) -> Double {
                sorted[max(0, Int(ceil(Double(sorted.count) * q)) - 1)] * 1000
            }
            p50 = percentile(0.50); p95 = percentile(0.95); p99 = percentile(0.99)
            samples = sorted.count
            slowPercent = 100 * Double(sorted.filter { $0 > 0.0125 }.count) / Double(sorted.count)
            start = now; intervals.removeAll(keepingCapacity: true)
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
    @StateObject private var combo = CombinedProbe()
    @StateObject private var long = LongSession()
    @State private var longRequest = true
    @State private var blindActive = false
    @State private var showDiagnostics = false
    @State private var showHistory = false
    @State private var confirmClear = false
    @State private var comboRate = 120
    @State private var comboDuration = 20
    @State private var fixed = false
    @State private var measuring = false
    @State private var captured = false
    @State private var backgroundTest = false
    @State private var animationMode = 0
    @State private var animationRunning = false
    @State private var thermal = ProcessInfo.processInfo.thermalState
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private var thermalLabel: String {
        switch thermal {
        case .nominal: return "正常"
        case .fair: return "温热"
        case .serious: return "较高"
        case .critical: return "严重"
        @unknown default: return "未知"
        }
    }
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("1.1 · 长期后台实验版").font(.subheadline).foregroundStyle(.secondary)
                    if !blindActive {
                        GroupBox("长期模式 · 环境音 + 刷新率请求") {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(long.running ? "已启动（系统仍可中断）" : "未启动").font(.headline)
                                Toggle("同时请求120Hz（关闭则为纯音频对照）", isOn: $longRequest).disabled(long.running)
                                HStack {
                                    Text("环境音音量")
                                    Slider(value: $long.volume, in: 0.10...1.0)
                                }
                                Text("播放可听的内置环境音；请保持舒适音量。支持与其他音频混合，但仍可能有冲突。不使用录屏、广播、画中画；没有软件20秒上限。")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button(long.running ? "停止长期模式" : "开启长期模式") {
                                    if long.running { long.stop() }
                                    else {
                                        probe.stop(); measuring = false; animationRunning = false
                                        showDiagnostics = false
                                        long.start(request120: longRequest) { text in combo.archive(text) }
                                    }
                                }.buttonStyle(.borderedProminent)
                                    .disabled(!long.running && (combo.armed || captured || lowPower || thermal == .serious || thermal == .critical))
                                Text("返回桌面或锁屏后可继续播放，回到本应用不会主动停止。后台回调可能停止，不能证明全局高刷。强制退出或重启后需手动开启。")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Text(long.report).font(.footnote).textSelection(.enabled)
                                Button("复制长期报告") { UIPasteboard.general.string = long.report }.disabled(!long.report.hasPrefix("Motion120"))
                                if !long.previousReport.isEmpty {
                                    DisclosureGroup("最近保存的长期快照（非实时状态）") {
                                        Text(long.previousReport).font(.footnote).textSelection(.enabled)
                                        Button("复制快照") { UIPasteboard.general.string = long.previousReport }
                                    }
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if !blindActive && !long.running {
                        GroupBox("快速体验 · 120Hz 请求") {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(combo.armed ? "已准备 / 短时诊断进行中" : "未运行后台请求")
                                    .font(.headline)
                                Text("热状态：\(thermalLabel) · 低电量：\(lowPower ? "开启" : "关闭") · 捕获：\(captured ? "检测到" : "未检测到")")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button(combo.armed ? "停止本轮" : "开始 120Hz 短时体验") {
                                    if combo.armed { combo.finish() }
                                    else {
                                        probe.stop(); measuring = false; animationRunning = false
                                        combo.arm(mode: 120, duration: 20)
                                    }
                                }.buttonStyle(.borderedProminent)
                                    .disabled(!combo.armed && (captured || lowPower || thermal == .serious || thermal == .critical))
                                Text("点击开始后立即回桌面，体验解锁、桌面和应用切换。每次最多20秒，系统可提前结束；返回本应用即停止。不会自动续期，不是全天高刷开关。")
                                    .font(.footnote).foregroundStyle(.secondary)
                                if combo.armed || !combo.report.hasPrefix("Motion120") {
                                    Text(combo.report).font(.footnote)
                                } else {
                                    let lines = combo.report.components(separatedBy: "\n")
                                    if lines.count > 1 { Text(lines[1]).font(.footnote).monospacedDigit() }
                                    if let last = lines.last { Text(last).font(.caption).foregroundStyle(.secondary) }
                                    DisclosureGroup("最近一次详细报告") {
                                        Text(combo.report).font(.footnote).textSelection(.enabled)
                                    }
                                }
                                Button("复制最近报告") { UIPasteboard.general.string = combo.report }
                                    .disabled(combo.armed || !combo.report.hasPrefix("Motion120"))
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        GroupBox("本地历史 · 最近30份") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("已保存 \(combo.history.count) 份。仅保存诊断报告，不采集屏幕内容；卸载可能清除记录。")
                                    .font(.footnote)
                                Button("复制全部历史") { UIPasteboard.general.string = combo.history.joined(separator: "\n\n————————\n\n") }
                                    .buttonStyle(.bordered).disabled(combo.history.isEmpty || combo.armed)
                                DisclosureGroup("查看历史", isExpanded: $showHistory) {
                                    ForEach(combo.history.indices, id: \.self) { index in
                                        DisclosureGroup("报告 \(index + 1) · \(combo.history[index].components(separatedBy: "\n").first ?? "")") {
                                            Text(combo.history[index]).font(.footnote).textSelection(.enabled)
                                        }
                                    }
                                }
                                Button("清除历史", role: .destructive) { confirmClear = true }
                                    .disabled(combo.history.isEmpty || combo.armed)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button(showDiagnostics ? "收起高级实验 A–F" : "展开高级实验 A–F") {
                            if showDiagnostics { probe.stop(); measuring = false; animationRunning = false }
                            showDiagnostics.toggle()
                        }.buttonStyle(.bordered).disabled(combo.armed)
                        Text("120Hz 是请求值；日志是本应用回调，不是桌面渲染帧率或屏幕物理刷新率。默认不录屏、不广播、不使用画中画。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if (showDiagnostics || blindActive) && !long.running {
                    BlindComparison(combo: combo, sessionActive: $blindActive, captured: captured) {
                        probe.stop(); measuring = false; animationRunning = false
                    }
                    if !blindActive {
                    GroupBox("A · 本应用帧率测试") {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("请求 120 / 120 / 120 Hz", isOn: $fixed)
                                .onChange(of: fixed) { value in if measuring { probe.begin(fixed: value, backgroundTest: backgroundTest) } }
                            Button(measuring ? "停止测量" : "开始测量") {
                                measuring.toggle()
                                if measuring { animationRunning = false; probe.begin(fixed: fixed, backgroundTest: backgroundTest) } else { probe.stop() }
                            }.buttonStyle(.borderedProminent).disabled(combo.armed || (!measuring && (captured || lowPower || thermal == .serious || thermal == .critical)))
                            Text("回调频率：\(probe.hz, specifier: "%.1f") Hz")
                            Text("P50 回调间隔：\(probe.p50, specifier: "%.2f") ms")
                            Text("P99 回调间隔：\(probe.p99, specifier: "%.2f") ms")
                            Text("间隔超过 12.5ms 的比例：\(probe.slowPercent, specifier: "%.1f")%")
                            Text("P95 回调间隔：\(probe.p95, specifier: "%.2f") ms")
                            Text("最近两秒窗口样本：\(probe.samples)")
                            Toggle("后台回调观察（不保活）", isOn: $backgroundTest).disabled(measuring)
                            Text(probe.backgroundReport).font(.footnote).textSelection(.enabled)
                            Button("复制诊断数据") {
                                UIPasteboard.general.string = String(format: "Motion120 1.1 | 120请求=%@ | %.1fHz | P50 %.2fms | P95 %.2fms | P99 %.2fms | >12.5ms %.1f%% | n=%d", fixed ? "开" : "关", probe.hz, probe.p50, probe.p95, probe.p99, probe.slowPercent, probe.samples) + " | 温度状态：\(thermalLabel) | 低电量：\(lowPower) | " + probe.backgroundReport
                            }.disabled(probe.samples == 0)
                            Text("仅测本应用 CADisplayLink 回调，不是屏幕物理刷新率，也不是其他 App 的帧率。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    GroupBox("B · 轻量捕获对照") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("扩展标识：\(embeddedBroadcastID() ?? "未发现内嵌广播扩展")")
                                .font(.footnote).textSelection(.enabled)
                            Text(captured ? "系统报告：屏幕正在被捕获（不一定来自本工具）" : "系统报告：未检测到屏幕捕获")
                            HStack {
                                Text("点击右侧系统广播按钮")
                                Spacer()
                                BroadcastPicker().frame(width: 60, height: 60)
                                    .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                                    .disabled(combo.armed || measuring || animationRunning)
                                    .allowsHitTesting(!combo.armed && !measuring && !animationRunning)
                            }
                            Text("若按钮不可见，打开控制中心，长按录屏按钮，选择 Motion120 轻量捕获。若列表没有该项，请检查签名时是否保留扩展。")
                            Text("启动后返回桌面或其他 App 测试。通过控制中心的屏幕广播按钮停止。系统会显示捕获提示。")
                            Text("扩展直接丢弃每个视频和音频缓冲区，不编码、不存储、不发送。系统仍有捕获开销；此前测试桌面有顿挫，不推荐日常开启。可单独手动测试，结束后请停止广播。")
                        }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    GroupBox("C · Core Animation 动画实验") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("直接给动画设置帧率偏好，不依赖录屏。只影响本应用动画。测试时先停止 A 和 B，以免互相影响。")
                                .font(.footnote).foregroundStyle(.secondary)
                            Picker("动画帧率偏好", selection: $animationMode) {
                                Text("默认").tag(0); Text("60").tag(60); Text("120").tag(120)
                            }.pickerStyle(.segmented)
                            Button(animationRunning ? "停止动画" : "开始动画") { animationRunning.toggle() }
                                .buttonStyle(.borderedProminent).disabled(measuring || captured || combo.armed || lowPower || thermal == .serious || thermal == .critical)
                            AnimationTrack(mode: animationMode, running: animationRunning && !measuring && !captured && !combo.armed && phase == .active)
                                .frame(height: 92)
                            Text("比较三个模式的移动圆点。120 是请求值，不是实测屏幕刷新率。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    GroupBox("D · 测试环境") {
                        VStack(alignment: .leading) {
                            Text("系统热状态：\(thermalLabel)（不是温度计）")
                            Text("低电量模式：\(lowPower ? "开启" : "关闭")")
                            Text("屏幕标称最大刷新率：\(UIScreen.main.maximumFramesPerSecond) Hz")
                            Text("当前系统：\(UIDevice.current.systemVersion)")
                            Text("当前捕获状态：\(captured ? "捕获中" : "未捕获")")
                        }.frame(maxWidth: .infinity, alignment: .leading).font(.subheadline)
                    }
                    GroupBox("E · 无捕获后台对照") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("关闭录屏、广播与画中画。无请求组不创建 CADisplayLink，仍使用相同短时诊断任务和计时器。")
                            Text(captured ? "系统报告：捕获中，请先停止" : "系统报告：未捕获")
                            Picker("请求频率", selection: $comboRate) {
                                Text("无请求").tag(0); Text("60").tag(60); Text("80").tag(80); Text("120").tag(120)
                            }.pickerStyle(.segmented).disabled(combo.armed)
                            Picker("诊断上限", selection: $comboDuration) {
                                Text("20秒").tag(20); Text("60秒").tag(60)
                            }.pickerStyle(.segmented).disabled(combo.armed)
                            Button(combo.armed ? "停止对照实验" : "开始对照实验") {
                                if combo.armed { combo.finish() }
                                else {
                                    probe.stop(); measuring = false; animationRunning = false
                                    combo.arm(mode: comboRate, duration: comboDuration)
                                }
                            }.buttonStyle(.borderedProminent).disabled(captured && !combo.armed)
                            Text(combo.report).font(.footnote).textSelection(.enabled)
                            Button("复制对照结果") { UIPasteboard.general.string = combo.report }
                                .disabled(combo.armed || !combo.report.hasPrefix("Motion120"))
                            Text("先比较无请求和120Hz，分别回桌面测试相同动作。每秒统计仅代表本应用回调；任务可能提前到期，不续期。只有实际系统界面改善才值得继续。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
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
                    } // Hide all mode-specific diagnostics during blind comparisons.
                    } // Advanced tools are collapsed by default.
                }.padding()
            }.navigationTitle("Motion120")
        }.alert("清除所有本地诊断报告？", isPresented: $confirmClear) {
            Button("清除", role: .destructive) { combo.clearHistory() }
            Button("取消", role: .cancel) {}
        }.onAppear { captured = UIScreen.main.isCaptured }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            captured = UIScreen.main.isCaptured
            combo.checkConditions(); long.checkConditions()
            if captured { probe.stop(); measuring = false; animationRunning = false }
        }.onChange(of: phase) { value in
            if value == .active {
                captured = UIScreen.main.isCaptured
                thermal = ProcessInfo.processInfo.thermalState
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                combo.returnedForeground(); long.returnedForeground()
                if probe.returnedForeground() { measuring = false }
            }
            if value == .background {
                combo.enteredBackground(); long.enteredBackground()
                animationRunning = false
                if measuring && backgroundTest { probe.enteredBackground() }
                else { measuring = false; probe.stop() }
            }
        }.onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            thermal = ProcessInfo.processInfo.thermalState
            combo.checkConditions(); long.checkConditions()
            if thermal == .serious || thermal == .critical { probe.stop(); measuring = false; animationRunning = false }
        }.onReceive(NotificationCenter.default.publisher(for: Notification.Name.NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            combo.checkConditions(); long.checkConditions()
            if lowPower { probe.stop(); measuring = false; animationRunning = false }
        }.onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { note in
            long.interruption(note)
        }.onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { note in
            long.routeChanged(note)
        }.onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification).receive(on: RunLoop.main)) { _ in
            long.stop(reason: "系统音频服务重置")
        }.onDisappear { long.stop(reason: "界面关闭"); probe.stop(); combo.finish(reason: "界面关闭"); measuring = false; animationRunning = false }
    }
}
