import SwiftUI

struct ScrollProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> ProbeView { ProbeView() }
    func updateUIView(_ uiView: ProbeView, context: Context) {}

    final class ProbeView: UIView {
        private var link: CADisplayLink?
        private weak var list: UIScrollView?
        private var last: CFTimeInterval?, budget = 0.0, intervals: [Double] = [], late = 0

        override func didMoveToWindow() {
            super.didMoveToWindow(); link?.invalidate(); link = nil
            guard window != nil else { return }
            isUserInteractionEnabled = false; isAccessibilityElement = true
            accessibilityIdentifier = "scroll-frame-sample"; accessibilityLabel = "滚动采样"
            let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
            display.add(to: .main, forMode: .common); link = display
        }

        private func list(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UICollectionView, scroll.bounds.height > 200 { return scroll }
            for child in view.subviews where !child.isHidden { if let found = list(in: child) { return found } }
            return nil
        }

        @objc private func tick(_ display: CADisplayLink) {
            if list?.window == nil, let window { list = list(in: window) }
            guard let list, list.isDragging || list.isDecelerating else {
                if last != nil, !intervals.isEmpty {
                    let sorted = intervals.sorted(), rank = Int(ceil(Double(sorted.count) * 0.95)) - 1
                    accessibilityValue = "\(sorted.count)|\(sorted[rank] * 1000)|\(late)"
                }
                last = nil; return
            }
            if let last, budget > 0, intervals.count < 4096 {
                let elapsed = display.timestamp - last
                intervals.append(elapsed); if elapsed > 1.5 * budget { late += 1 }
            }
            last = display.timestamp; budget = display.targetTimestamp - display.timestamp
        }
    }
}
