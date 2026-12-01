import SwiftUI
import UIKit
import QuartzCore

// One bounded, user-initiated diagnostic task. No renewal or persistent background mode.
final class CombinedProbe: NSObject, ObservableObject {
    @Published private(set) var armed = false
    @Published private(set) var blindUsable = false
    @Published private(set) var report = "尚未进行对照实验"
    @Published private(set) var history: [String] = UserDefaults.standard.stringArray(forKey: "Motion120.final.history") ?? []
    private var recordHistory = true

    // Only completed reports, bounded local storage; never write on each frame.
    func archive(_ text: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        history.insert(stamp + "\n" + text, at: 0)
        if history.count > 30 { history = Array(history.prefix(30)) }
        UserDefaults.standard.set(history, forKey: "Motion120.final.history")
    }
    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: "Motion120.final.history")
    }
    private var display: CADisplayLink?
    private var heartbeat: Timer?
    private var armTimeout: Timer?
    private var task: UIBackgroundTaskIdentifier = .invalid
    private var taskNote = "未申请"
    private var start: Double?
    private var mode = 0
    private var limit = 20.0
    private var counts: [Int] = []
    private var beats: [Int] = []
    private var intervals: [Double] = []
    private var remaining: [(Double, Double)] = []
    private var lastFrame: Double?
    private var lastBeat: Double?
    private var total = 0
    private var afterTwo = 0
    private var thermalStart = "未知"
    private var lowPowerStart = false
    private var lastCapture = false

    private func thermalLabel() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "正常"
        case .fair: return "温热"
        case .serious: return "较高"
        case .critical: return "严重"
        @unknown default: return "未知"
        }
    }

    func arm(mode requested: Int, duration: Int, saveHistory: Bool = true) {
        if armed { finish(reason: "重新开始") }
        blindUsable = false
        recordHistory = saveHistory
        guard !UIScreen.main.isCaptured else {
            report = "请先停止屏幕广播、录屏及画中画高刷，再开始无捕获对照。"
            return
        }
        guard ProcessInfo.processInfo.thermalState != .serious,
              ProcessInfo.processInfo.thermalState != .critical else {
            report = "设备热状态较高，请冷却后再测试。"
            return
        }
        guard !ProcessInfo.processInfo.isLowPowerModeEnabled else {
            report = "低电量模式已开启，请关闭后再启动请求。"
            return
        }
        guard [0, 60, 80, 120].contains(requested) else { return }
        mode = requested; limit = duration == 60 ? 60 : 20
        counts = Array(repeating: 0, count: Int(limit))
        beats = Array(repeating: 0, count: Int(limit))
        intervals = []; remaining = []; start = nil
        lastFrame = nil; lastBeat = nil; total = 0; afterTwo = 0
        thermalStart = thermalLabel(); lowPowerStart = ProcessInfo.processInfo.isLowPowerModeEnabled
        lastCapture = false; armed = true
        task = UIApplication.shared.beginBackgroundTask(withName: "Motion120 finite comparison") { [weak self] in
            self?.finish(reason: "系统结束短时诊断")
        }
        taskNote = task == .invalid ? "未获准" : "已取得任务标识"
        if task == .invalid { finish(reason: "系统未授予后台任务"); return }
        if requested != 0 {
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            let rate = Float(requested)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
            link.add(to: .main, forMode: .common)
            display = link
        }
        report = "已准备（\(requested == 0 ? "无帧率请求" : "\(requested)Hz请求")）。请立即返回桌面；最多观察\(Int(limit))秒，系统可以提前结束。"
        let timeout = Timer(timeInterval: 15, repeats: false) { [weak self] _ in
            guard let self = self, self.start == nil else { return }
            self.finish(reason: "未及时离开应用")
        }
        armTimeout = timeout
        RunLoop.main.add(timeout, forMode: .common)
    }

    func enteredBackground() {
        guard armed, start == nil else { return }
        armTimeout?.invalidate(); armTimeout = nil
        start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.heartbeatTick() }
        heartbeat = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func returnedForeground() {
        if armed, start != nil { finish(reason: "返回前台") }
    }

    @objc private func tick(_ sender: CADisplayLink) {
        guard let began = start, UIApplication.shared.applicationState == .background else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - began
        guard elapsed >= 0 else { return }
        guard elapsed < limit else { finish(reason: "达到诊断上限"); return }
        counts[Int(elapsed)] += 1; total += 1
        if elapsed >= 2 {
            afterTwo += 1
            if let previous = lastFrame, previous >= 2 { intervals.append((elapsed - previous) * 1000) }
        }
        lastFrame = elapsed
    }

    private func heartbeatTick() {
        guard let began = start, UIApplication.shared.applicationState == .background else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - began
        guard elapsed >= 0 else { return }
        guard elapsed < limit else { finish(reason: "达到诊断上限"); return }
        beats[Int(elapsed)] += 1; lastBeat = elapsed
        if task != .invalid {
            let seconds = UIApplication.shared.backgroundTimeRemaining
            if seconds.isFinite && seconds >= 0 && seconds < 86400,
               remaining.last.map({ elapsed - $0.0 >= 0.9 }) ?? true {
                remaining.append((elapsed, seconds))
            }
        }
        checkConditions()
    }

    func checkConditions() {
        guard armed else { return }
        if UIScreen.main.isCaptured { lastCapture = true; finish(reason: "检测到屏幕捕获，取消无捕获实验"); return }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { finish(reason: "开启低电量模式，主动结束"); return }
        if ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical {
            finish(reason: "热状态较高，主动结束")
        }
    }

    func finish(reason: String = "手动停止") {
        guard armed else { return }
        display?.invalidate(); display = nil
        heartbeat?.invalidate(); heartbeat = nil
        armTimeout?.invalidate(); armTimeout = nil
        let end = start.map { max(0, ProcessInfo.processInfo.systemUptime - $0) }
        func seconds(_ value: Double?) -> String { value.map { String(format: "%.2fs", $0) } ?? "无" }
        let sorted = intervals.sorted()
        func percentile(_ q: Double) -> String {
            guard !sorted.isEmpty else { return "无" }
            return String(format: "%.2fms", sorted[max(0, Int(ceil(Double(sorted.count) * q)) - 1)])
        }
        // Include only seconds that could have been observed; mark incomplete last bin.
        let span = min(limit, end ?? 0)
        // A trial must contain a substantial observed background interval, not just a transition.
        // Keep rejection messages neutral in the blind UI.
        blindUsable = (reason == "返回前台" || reason == "达到诊断上限")
            && span >= 10 && (lastBeat ?? -100) >= span - 1.5
            && !lastCapture && !UIScreen.main.isCaptured && !lowPowerStart
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && ProcessInfo.processInfo.thermalState != .serious
            && ProcessInfo.processInfo.thermalState != .critical
            && (mode == 0 || ((lastFrame ?? -100) >= span - 1.5 && afterTwo > 0))
        let bins = min(counts.count, Int(ceil(span)))
        let slowCount = sorted.filter { $0 > 12.5 }.count
        let longCount = sorted.filter { $0 >= 50 }.count
        let slowRatio = sorted.isEmpty ? "无" : String(format: "%.1f%%", 100 * Double(slowCount) / Double(sorted.count))
        let maxGap = sorted.last.map { String(format: "%.2fms", $0) } ?? "无"
        let tail = mode != 0 && start != nil ? seconds(max(0, span - (lastFrame ?? 0))) : "无"
        let table = (0..<bins).map { index in
            let partial = Double(index + 1) > span ? "*" : ""
            return "\(index)-\(index+1)\(partial):\(counts[index])/\(beats[index])"
        }.joined(separator: " ")
        let rem = remaining.map { String(format: "%.1f:%.1f", $0.0, $0.1) }.joined(separator: " ")
        let mean = span > 2 && mode != 0 ? String(format: "%.1fHz", Double(afterTwo) / (span - 2)) : "无"
        report = [
            "Motion120 1.1 | 无捕获对照 | 请求=\(mode == 0 ? "无DisplayLink" : "\(mode)Hz") | 上限=\(Int(limit))s | 任务=\(taskNote)",
            "离开至结束=\(seconds(end)) | 帧回调=\(total) | 2秒后=\(afterTwo) | 2秒后全窗口平均=\(mean)",
            "最后帧=\(seconds(lastFrame)) | 最后计时器=\(seconds(lastBeat)) | P50=\(percentile(0.5)) | P95=\(percentile(0.95)) | P99=\(percentile(0.99)) | 间隔样本=\(sorted.count)",
            "回调间隔>12.5ms=\(slowRatio) | ≥50ms次数=\(longCount) | 最大间隔=\(maxGap) | 末尾无回调时长=\(tail)",
            "每秒帧回调/计时器（*不满1秒）：\(table)",
            "后台剩余时间（离开秒:剩余秒）：\(rem.isEmpty ? "无有效读数" : rem)",
            "热状态=\(thermalStart)→\(thermalLabel()) | 低电量=\(lowPowerStart)→\(ProcessInfo.processInfo.isLowPowerModeEnabled) | 检测到捕获=\(lastCapture) | 结束=\(reason)"
        ].joined(separator: "\n")
        start = nil
        if task != .invalid {
            let token = task; task = .invalid
            UIApplication.shared.endBackgroundTask(token)
        }
        if recordHistory { archive(report) }
        armed = false
    }
}
