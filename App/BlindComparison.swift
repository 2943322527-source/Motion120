import SwiftUI
import UIKit

private struct BlindRecord {
    let mode: Int
    let score: Int
    let report: String
}

// Two balanced, independently randomized pairs. No capture, no background renewal.
// This is a subjective screening test, not a measurement of another process or the panel.
struct BlindComparison: View {
    @ObservedObject var combo: CombinedProbe
    @Binding var sessionActive: Bool
    let captured: Bool
    let stopOtherProbes: () -> Void

    @State private var plan: [Int] = []
    @State private var records: [BlindRecord] = []
    @State private var started = false
    @State private var revealed = false
    @State private var status = ""

    private var report: String {
        guard records.count == 4 else { return "" }
        let zero = records.filter { $0.mode == 0 }.map(\.score)
        let high = records.filter { $0.mode == 120 }.map(\.score)
        var wins = 0, ties = 0, losses = 0
        for start in [0, 2] {
            let pair = Array(records[start..<(start + 2)])
            let h = pair.first { $0.mode == 120 }!.score
            let z = pair.first { $0.mode == 0 }!.score
            if h > z { wins += 1 } else if h == z { ties += 1 } else { losses += 1 }
        }
        let head = "Motion120 1.1 | 四轮随机盲测 | 120胜=\(wins) 平=\(ties) 负=\(losses) | 无请求评分=\(zero) | 120请求评分=\(high)"
        let detail = records.enumerated().map { index, item in
            "第\(index + 1)轮 | 请求=\(item.mode == 0 ? "无" : "120Hz") | 流畅度=\(item.score)/5\n\(item.report)"
        }.joined(separator: "\n\n")
        return head + "\n\n" + detail
    }

    var body: some View {
        GroupBox("F · 随机盲测（可选）") {
            VStack(alignment: .leading, spacing: 12) {
                if !sessionActive {
                    Text("比较后台无请求和120Hz请求。两组均使用相同短时任务；不录屏、不广播、不使用画中画。仅用于判断实际桌面流畅度是否值得继续研究。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("开始四轮盲测") {
                        stopOtherProbes()
                        plan = [0, 120].shuffled() + [0, 120].shuffled()
                        records = []; started = false; revealed = false; status = ""
                        sessionActive = true
                    }.buttonStyle(.borderedProminent).disabled(combo.armed || captured)
                } else if revealed {
                    Text("四轮已完成，模式已揭晓。").font(.headline)
                    Text(report).font(.footnote).textSelection(.enabled)
                    Button("复制完整盲测结果") { UIPasteboard.general.string = report }
                        .buttonStyle(.borderedProminent)
                    Text("评分只反映体感，不是实际屏幕刷新率。四轮仅用于初筛；没有可重复的改善就不应继续延长后台运行。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("结束盲测，返回原功能") { sessionActive = false }
                } else if records.count == 4 {
                    Text("四轮评分已记录。现在可以揭晓模式。")
                    Button("揭晓结果") { revealed = true; combo.archive(report) }.buttonStyle(.borderedProminent)
                } else {
                    Text("第 \(records.count + 1) / 4 轮 · 模式隐藏").font(.headline)
                    ProgressView(value: Double(records.count), total: 4)
                    if combo.armed {
                        Text("请立即返回桌面。重复相同的滑动动作约12–15秒，再返回本软件。不要超过20秒才开始体验。")
                        Button("取消本轮") { combo.finish(reason: "手动取消盲测"); started = false; status = "已取消，可重做本轮。" }
                    } else if started && combo.blindUsable {
                        Text("本轮结束。先给桌面滑动流畅度评分，再开始下一轮。")
                        Text("1 很不流畅 · 2 较差 · 3 平常 · 4 较顺 · 5 非常顺").font(.footnote)
                        HStack {
                            ForEach(1...5, id: \.self) { score in
                                Button("\(score)") {
                                    guard records.count < plan.count else { return }
                                    records.append(BlindRecord(mode: plan[records.count], score: score, report: combo.report))
                                    started = false; status = "评分已记录。"
                                }.buttonStyle(.bordered)
                            }
                        }
                        Button("本轮作废，重新测试") { started = false; status = "本轮已作废。" }
                    } else {
                        if started { Text("本轮有效观察不足或运行条件不合格，请重做。模式保持隐藏。").foregroundStyle(.secondary) }
                        Button("开始本轮") {
                            guard records.count < plan.count else { return }
                            stopOtherProbes()
                            status = ""; started = true
                            combo.arm(mode: plan[records.count], duration: 20, saveHistory: false)
                        }.buttonStyle(.borderedProminent).disabled(captured || ProcessInfo.processInfo.isLowPowerModeEnabled)
                        Text("用同一桌面、同样的滑动速度与动作。测试前关闭低电量、广播、录屏及其他高刷软件。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    Button("退出整组盲测", role: .cancel) {
                        if combo.armed { combo.finish(reason: "退出盲测") }
                        sessionActive = false; plan = []; records = []; started = false; revealed = false; status = ""
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
