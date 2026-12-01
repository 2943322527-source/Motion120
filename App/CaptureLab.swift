import SwiftUI
import UIKit
import CoreMedia

#if MOTION_SCK && canImport(ScreenCaptureKit)
import ScreenCaptureKit

// Explicit user-approved display capture. No frame contents are read or retained.
@available(iOS 27.0, *)
final class CaptureLab: NSObject, ObservableObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    @Published private(set) var state = "未启动"
    @Published private(set) var busy = false
    @Published private(set) var running = false
    @Published private(set) var received: UInt64 = 0
    @Published private(set) var recentFPS = 0.0
    @Published private(set) var lastAge: Double? = nil
    private var stream: SCStream?
    private var observing = false
    private var requestedFPS = 120
    private var requestedWidth = 128
    private let sampleQueue = DispatchQueue(label: "net.motionlab.capture.samples", qos: .utility)
    private let lock = NSLock()
    private var counter: UInt64 = 0
    private var lastSample: TimeInterval = 0
    private var previousCount: UInt64 = 0
    private var previousTime: TimeInterval = 0

    // UI calls and picker/delegate state transitions run on the main queue.
    func select(fps: Int, width: Int) {
        guard !busy, !running else { return }
        requestedFPS = fps; requestedWidth = width
        let picker = SCContentSharingPicker.shared
        let config = SCContentSharingPickerConfiguration()
        config.showsMicrophoneControl = false
        config.showsCameraControl = false
        picker.defaultConfiguration = config
        if !observing { picker.add(self); observing = true }
        picker.isActive = true
        busy = true
        state = "等待你在系统界面确认共享全屏"
        picker.present()
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.busy, self.stream == nil else { return }
            self.state = "已取消"; self.busy = false; self.releasePicker()
        }
    }
    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.stream == nil else { return }
            self.state = "选择器失败：\(error.localizedDescription)"; self.busy = false; self.releasePicker()
        }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for oldStream: SCStream?) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.busy, self.stream == nil else { return }
            self.start(filter: filter)
        }
    }

    private func start(filter: SCContentFilter) {
        let config = SCStreamConfiguration()
        config.width = requestedWidth
        // Approximate portrait aspect ratio, even dimensions.
        config.height = requestedWidth == 128 ? 278 : 556
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(requestedFPS))
        config.queueDepth = 3
        config.capturesAudio = false
        let candidate = SCStream(filter: filter, configuration: config, delegate: self)
        resetCounters()
        do {
            try candidate.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            stream = candidate
            state = "正在启动捕获…"
        } catch {
            state = "添加输出失败：\(error.localizedDescription)"; busy = false; releasePicker(); return
        }
        Task { @MainActor in
            do {
                try await candidate.startCapture()
                guard stream === candidate else { return }
                running = true; busy = false
                state = "捕获已启动，返回桌面测试"
            } catch {
                guard stream === candidate else { return }
                stream = nil; running = false; busy = false
                state = "启动失败：\(error.localizedDescription)"; releasePicker()
            }
        }
    }

    func stop() {
        guard !busy, let candidate = stream else { return }
        busy = true; state = "正在停止…"
        Task { @MainActor in
            do {
                try await candidate.stopCapture()
                guard stream === candidate else { return }
                refreshStats(); stream = nil; running = false; busy = false
                state = "已停止"; releasePicker()
            } catch {
                guard stream === candidate else { return }
                busy = false; state = "停止失败：\(error.localizedDescription)，请用系统捕获控件停止"
            }
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.stream === stream else { return }
            self.refreshStats(); self.stream = nil; self.running = false; self.busy = false
            self.state = "系统已停止：\(error.localizedDescription)"; self.releasePicker()
        }
    }
    private func releasePicker() {
        if observing {
            SCContentSharingPicker.shared.remove(self)
            SCContentSharingPicker.shared.isActive = false
            observing = false
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        // Only count callbacks and record monotonic time; never read sampleBuffer.
        lock.lock(); counter += 1; lastSample = ProcessInfo.processInfo.systemUptime; lock.unlock()
    }
    private func resetCounters() {
        lock.lock(); counter = 0; lastSample = 0; lock.unlock()
        received = 0; recentFPS = 0; lastAge = nil; previousCount = 0
        previousTime = ProcessInfo.processInfo.systemUptime
    }
    func refreshStats() {
        guard stream != nil else { return }
        lock.lock(); let n = counter; let last = lastSample; lock.unlock()
        let now = ProcessInfo.processInfo.systemUptime
        let dt = now - previousTime
        received = n; lastAge = last > 0 ? max(0, now - last) : nil
        if dt >= 0.5 {
            recentFPS = Double(n - previousCount) / dt
            previousCount = n; previousTime = now
        }
    }
}

@available(iOS 27.0, *)
struct CaptureLabView: View {
    @StateObject private var lab = CaptureLab()
    @State private var fps = 120
    @State private var width = 128
    @Environment(\.scenePhase) private var phase
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        GroupBox("C · 新接口全屏实验（iOS 27）") {
            VStack(alignment: .leading, spacing: 12) {
                Text("使用 ScreenCaptureKit。由你确认全屏共享；不读取画面内容，不编码、不保存、不上传，不使用麦克风或摄像头。系统捕获指示会保留。")
                Picker("捕获上限", selection: $fps) {
                    ForEach([30, 60, 120], id: \.self) { Text("\($0) fps").tag($0) }
                }.pickerStyle(.segmented).disabled(lab.busy || lab.running)
                Picker("输出宽度", selection: $width) {
                    Text("128 px").tag(128); Text("256 px").tag(256)
                }.pickerStyle(.segmented).disabled(lab.busy || lab.running)
                HStack {
                    Button("开始全屏实验") { lab.select(fps: fps, width: width) }
                        .buttonStyle(.borderedProminent).disabled(lab.busy || lab.running)
                    Button("停止") { lab.stop() }.buttonStyle(.bordered)
                        .disabled(lab.busy || !lab.running)
                }
                Text("状态：\(lab.state)").foregroundStyle(.primary)
                Text("累计视频回调：\(lab.received)")
                Text("最近统计区间：\(lab.recentFPS, specifier: "%.1f") 次/秒")
                if let age = lab.lastAge { Text("距最近回调：\(age, specifier: "%.1f") 秒") }
                Text("这些是捕获回调，不是屏幕刷新率。先停止 A、B 及其他高刷工具。启动后回桌面滑动约 15 秒，再回来检查回调是否增长。卡顿或发热时立即停止。不要打开敏感信息。")
                    .foregroundStyle(.secondary)
            }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        }.onReceive(timer) { _ in if phase == .active { lab.refreshStats() } }
         .onChange(of: phase) { value in if value == .active { lab.refreshStats() } }
    }
}
#endif

struct NewCaptureSection: View {
    var body: some View {
        #if MOTION_SCK && canImport(ScreenCaptureKit)
        if #available(iOS 27.0, *) { CaptureLabView() }
        else { Text("C 模式需要 iOS 27 或更高系统。") }
        #else
        GroupBox("C · 新接口全屏实验") {
            Text("本 IPA 用旧版 SDK 编译，未包含 ScreenCaptureKit 模式。请使用 xcode-27 工作流重新编译。A、B 仍可使用。")
                .font(.subheadline)
        }
        #endif
    }
}
