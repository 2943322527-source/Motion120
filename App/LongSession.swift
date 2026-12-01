import SwiftUI
import UIKit
import QuartzCore
import AVFoundation

// User-initiated, audible ambient playback. No background-task renewal, no silent audio trick.
// Callback data are local observations, not system rendering measurements.
final class LongSession: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var running = false
    @Published private(set) var report = "尚未开启长期模式"
    @Published private(set) var previousReport = UserDefaults.standard.string(forKey: "Motion120.long.checkpoint") ?? ""
    @Published var volume: Double = 0.20 {
        didSet { player?.volume = Float(volume) }
    }
    private var player: AVAudioPlayer?
    private var display: CADisplayLink?
    private var timer: Timer?
    private var began = 0.0
    private var bgStart: Double?
    private var bgSeconds = 0.0
    private var frames = 0
    private var beats = 0
    private var lastFrame: Double?
    private var lastBeat: Double?
    private var previousFrame: Double?
    private var maxGap = 0.0
    private var gaps50 = 0
    private var slow = 0
    private var intervals = 0
    private var savedAt = 0.0
    private var updatedAt = 0.0
    private var windows: [String] = []
    private var windowStart = 0.0
    private var windowFrames = 0
    private var windowBG = 0.0
    private var archive: ((String) -> Void)?
    private var startDate = ""
    private var request = true
    private var lastBGFrame: Double?
    private var sessionActive = false
    private let key = "Motion120.long.checkpoint"
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func unsafeReason() -> String? {
        if UIScreen.main.isCaptured { return "检测到屏幕捕获" }
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return "低电量模式" }
        let thermal = ProcessInfo.processInfo.thermalState
        if thermal == .serious || thermal == .critical { return "设备热状态较高" }
        return nil
    }
    func start(request120: Bool, archive: @escaping (String) -> Void) {
        guard !running else { return }
        if let reason = unsafeReason() { report = "未启动：" + reason; return }
        // Keep the previous checkpoint if a killed session never reached its stop handler.
        let oldCheckpoint = UserDefaults.standard.string(forKey: key)
        guard let url = Bundle.main.url(forResource: "Ambient", withExtension: "wav") else {
            report = "启动失败：未找到内置音频资源"; return
        }
        do {
            let audio = try AVAudioPlayer(contentsOf: url)
            audio.numberOfLoops = -1
            audio.volume = Float(volume)
            audio.delegate = self
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            sessionActive = true
            player = audio
            guard audio.prepareToPlay(), audio.play() else {
                releaseAudio(); report = "启动失败：音频无法播放"; return
            }
        } catch {
            releaseAudio(); report = "音频启动失败：\(error.localizedDescription)"; return
        }
        if let old = oldCheckpoint, old.contains("状态=运行中快照") {
            archive(old + "\n上次未正常结束；快照之后是否运行未知。")
        }
        self.archive = archive
        self.request = request120
        began = now; startDate = ISO8601DateFormatter().string(from: Date())
        bgStart = nil; bgSeconds = 0; frames = 0; beats = 0
        lastFrame = nil; lastBeat = nil; previousFrame = nil; lastBGFrame = nil
        maxGap = 0; gaps50 = 0; slow = 0; intervals = 0
        savedAt = began; updatedAt = began; windows = []
        windowStart = began; windowFrames = 0; windowBG = 0
        running = true
        if request120 {
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            display = link
        }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.heartbeat() }
        timer = t; RunLoop.main.add(t, forMode: .common)
        checkpoint(at: began, reason: "运行中快照", save: true)
    }
    private func backgroundDuration(_ t: Double) -> Double {
        bgSeconds + (bgStart.map { max(0, t - $0) } ?? 0)
    }
    func enteredBackground() {
        guard running, bgStart == nil else { return }
        let t = now; bgStart = t; previousFrame = nil; lastBGFrame = nil
        checkpoint(at: t, reason: "运行中快照", save: true)
    }
    func returnedForeground() {
        guard running else { return }
        let t = now
        if let b = bgStart { bgSeconds += max(0, t - b); bgStart = nil }
        previousFrame = nil
        checkConditions()
        if running { checkpoint(at: t, reason: "运行中快照", save: true) }
    }
    @objc private func tick(_ sender: CADisplayLink) {
        guard running, bgStart != nil, UIApplication.shared.applicationState == .background else { return }
        let t = now; frames += 1; lastFrame = t; lastBGFrame = t
        if let p = previousFrame {
            let dt = (t - p) * 1000
            intervals += 1; if dt > 12.5 { slow += 1 }; if dt >= 50 { gaps50 += 1 }
            maxGap = max(maxGap, dt)
        }
        previousFrame = t
    }
    func checkConditions() {
        guard running else { return }
        if let reason = unsafeReason() { stop(reason: reason); return }
        if player?.isPlaying != true { stop(reason: "音频播放停止或被系统中断") }
    }
    private func heartbeat() {
        guard running else { return }
        checkConditions(); guard running else { return }
        let t = now
        if bgStart != nil, UIApplication.shared.applicationState == .background { beats += 1; lastBeat = t }
        if t - windowStart >= 30 {
            let b = backgroundDuration(t)
            let delta = b - windowBG
            let hz = delta > 0 && request ? String(format: "%.1fHz", Double(frames - windowFrames) / delta) : "无数据"
            windows.append(String(format: "%.0fs | 后台 %.1fs | 回调 %@", t - began, delta, hz))
            if windows.count > 20 { windows.removeFirst() }
            windowStart = t; windowFrames = frames; windowBG = b
        }
        if t - savedAt >= 30 { checkpoint(at: t, reason: "运行中快照", save: true) }
        else if UIApplication.shared.applicationState == .active, t - updatedAt >= 5 {
            checkpoint(at: t, reason: "运行中快照", save: false)
        }
    }
    private func checkpoint(at t: Double, reason: String, save: Bool) {
        let bg = backgroundDuration(t)
        let hz = bg > 0 && request ? String(format: "%.1fHz", Double(frames) / bg) : "无"
        let tail = lastBGFrame.map { String(format: "%.1fs", max(0, t - $0)) } ?? "无回调"
        let slowText = intervals > 0 ? String(format: "%.1f%%", Double(slow) * 100 / Double(intervals)) : "无"
        let gapText = intervals > 0 ? String(format: "%.2fms", maxGap) : "无"
        let lastF = lastFrame.map { String(format: "%.1fs", $0 - began) } ?? "无"
        let lastB = lastBeat.map { String(format: "%.1fs", $0 - began) } ?? "无"
        report = ["Motion120 1.1 | 长期音频实验 | 请求=\(request ? "120Hz" : "无DisplayLink") | 状态=\(reason)",
                  "启动UTC=\(startDate) | 快照UTC=\(ISO8601DateFormatter().string(from: Date()))",
                  String(format: "会话经过=%.1fs | 累计后台=%.1fs | 后台回调=%d | 全后台窗口平均=%@", t - began, bg, frames, hz),
                  "后台计时器=\(beats) | 最后回调(启动后)=\(lastF) | 最后计时器(启动后)=\(lastB)",
                  "本次离开后最后回调距快照=\(bgStart != nil ? tail : "已回前台") | >12.5ms=\(slowText) | ≥50ms=\(gaps50) | 最大间隔=\(gapText)",
                  "音频播放=\(player?.isPlaying == true ? "是" : "否") | 热状态=\(ProcessInfo.processInfo.thermalState.rawValue) | 低电量=\(ProcessInfo.processInfo.isLowPowerModeEnabled)",
                  "最近20个统计窗口（可能含锁屏或挂起；非物理刷新率）：\n" + windows.joined(separator: "\n")].joined(separator: "\n")
        updatedAt = t
        if save {
            savedAt = t; previousReport = report
            UserDefaults.standard.set(report, forKey: key)
        }
    }
    private func releaseAudio() {
        player?.stop(); player = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            sessionActive = false
        }
    }
    func stop(reason: String = "手动关闭") {
        guard running else { return }
        let t = now
        display?.invalidate(); display = nil; timer?.invalidate(); timer = nil
        running = false; releaseAudio()
        checkpoint(at: t, reason: reason, save: true)
        archive?(report); archive = nil
        bgStart = nil; previousFrame = nil
    }
    func interruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
        stop(reason: "系统音频中断（需手动重新开启）")
    }
    func routeChanged(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        stop(reason: "耳机或音频输出断开")
    }
    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        DispatchQueue.main.async { [weak self] in self?.stop(reason: "音频解码错误") }
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in self?.stop(reason: "音频播放结束") }
    }
}
