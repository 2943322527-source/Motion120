import SwiftUI
import UIKit
import QuartzCore

// A bounded diagnostic, not a global refresh-rate switch. No permanent background mode.
final class CombinedProbe: NSObject, ObservableObject {
    @Published private(set) var armed = false
    @Published private(set) var report = "尚未进行组合实验"
    private var display: CADisplayLink?
    private var heartbeat: Timer?
    private var armTimeout: Timer?
    private var task: UIBackgroundTaskIdentifier = .invalid
    private var taskNote = "未申请"
    private var captureAtArm = false
    private var start: Double?
    private var callbackCount = 0
    private var lateCallbackCount = 0
    private var lastCallback: Double?
    private var heartbeatCount = 0
    private var lastHeartbeat: Double?
    private let limit = 15.0
    private var requested = true

    func arm(extended: Bool, fixed: Bool) {
        if armed { finish(reason: "重新开始") }
        requested = fixed
        captureAtArm = UIScreen.main.isCaptured
        callbackCount = 0; lateCallbackCount = 0; lastCallback = nil
        heartbeatCount = 0; lastHeartbeat = nil; start = nil
        taskNote = "未申请"
        armed = true
        if extended {
            task = UIApplication.shared.beginBackgroundTask(withName: "Motion120 bounded diagnostics") { [weak self] in
                self?.finish(reason: "系统结束短时诊断")
            }
            taskNote = task == .invalid ? "申请未获准" : "已取得任务标识（时间由系统决定）"
        }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        if fixed { link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120) }
        link.add(to: .main, forMode: .common)
        display = link
        report = "已准备。请在 20 秒内返回桌面，停留约 12 秒后回来。"
        let timeout = Timer(timeInterval: 20, repeats: false) { [weak self] _ in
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
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.heartbeatTick()
        }
        heartbeat = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func returnedForeground() {
        if armed, start != nil { finish(reason: "返回前台") }
    }

    @objc private func tick(_ sender: CADisplayLink) {
        guard let began = start, UIApplication.shared.applicationState == .background else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - began
        guard elapsed < limit else { finish(reason: "达到15秒诊断上限"); return }
        callbackCount += 1
        if elapsed >= 2 { lateCallbackCount += 1 }
        lastCallback = elapsed
    }

    private func heartbeatTick() {
        guard let began = start, UIApplication.shared.applicationState == .background else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - began
        guard elapsed < limit else { finish(reason: "达到15秒诊断上限"); return }
        heartbeatCount += 1
        lastHeartbeat = elapsed
    }

    func finish(reason: String = "手动停止") {
        guard armed else { return }
        display?.invalidate(); display = nil
        heartbeat?.invalidate(); heartbeat = nil
        armTimeout?.invalidate(); armTimeout = nil
        let end = start.map { ProcessInfo.processInfo.systemUptime - $0 }
        func seconds(_ value: Double?) -> String { value.map { String(format: "%.2fs", $0) } ?? "无" }
        report = "Motion120 0.4 | 组合实验 | 捕获（开始时）=\(captureAtArm ? "开" : "关") | 120请求=\(requested ? "开" : "关") | 短时任务=\(taskNote) | 离开至结束=\(seconds(end)) | 后台帧回调=\(callbackCount) | 2秒后帧回调=\(lateCallbackCount) | 最后帧回调=\(seconds(lastCallback)) | 计时器回调=\(heartbeatCount) | 最后计时器=\(seconds(lastHeartbeat)) | 结束=\(reason)"
        start = nil; armed = false
        if task != .invalid {
            let token = task; task = .invalid
            UIApplication.shared.endBackgroundTask(token)
        }
    }
}
