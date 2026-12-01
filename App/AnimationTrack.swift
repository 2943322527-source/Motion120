import SwiftUI
import UIKit
import QuartzCore

// A real Core Animation moving layer. No display link is installed by this view.
struct AnimationTrack: UIViewRepresentable {
    let mode: Int
    let running: Bool
    func makeUIView(context: Context) -> TrackView { TrackView() }
    func updateUIView(_ uiView: TrackView, context: Context) { uiView.configure(mode: mode, running: running) }
    static func dismantleUIView(_ uiView: TrackView, coordinator: ()) { uiView.layer.removeAllAnimations(); uiView.configure(mode: 0, running: false) }
}

final class TrackView: UIView {
    private let dot = CALayer()
    private var mode = 0
    private var running = false
    private var previousWidth: CGFloat = 0
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .tertiarySystemFill
        layer.cornerRadius = 12
        clipsToBounds = true
        dot.backgroundColor = UIColor.systemBlue.cgColor
        dot.bounds = CGRect(x: 0, y: 0, width: 24, height: 24)
        dot.cornerRadius = 12
        layer.addSublayer(dot)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        dot.position = CGPoint(x: 18, y: bounds.midY)
        CATransaction.commit()
        if previousWidth != bounds.width { previousWidth = bounds.width; restart() }
    }
    func configure(mode: Int, running: Bool) {
        guard self.mode != mode || self.running != running else { return }
        self.mode = mode; self.running = running; restart()
    }
    private func restart() {
        dot.removeAllAnimations()
        guard running, bounds.width > 40 else { return }
        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = 18.0
        animation.toValue = Double(bounds.width - 18)
        animation.duration = 0.65
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        if mode != 0 {
            let fps = Float(mode)
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        }
        dot.add(animation, forKey: "motion120.test")
    }
}
