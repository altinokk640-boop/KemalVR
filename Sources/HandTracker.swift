import ARKit
import Vision

struct Hand {
    var point: CGPoint   // imleç, ekran koordinatı
    var pinch: CGFloat   // parmak arası / el boyu
}

final class HandTracker {
    var onUpdate: ((Hand?) -> Void)?
    var onClap: (() -> Void)?

    private let queue = DispatchQueue(label: "hands", qos: .userInteractive)
    private var busy = false
    private var smooth: CGPoint?
    private var apartTime = 0.0
    private var clapTime = 0.0
    private var misses = 0

    func process(_ frame: ARFrame, viewport: CGSize) {
        if busy { return }
        busy = true
        let image = frame.capturedImage
        let time = frame.timestamp
        let display = frame.displayTransform(for: .landscapeRight, viewportSize: viewport)

        queue.async {
            let request = VNDetectHumanHandPoseRequest()
            request.maximumHandCount = 2
            try? VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform([request])
            let results = request.results ?? []

            func screen(_ p: CGPoint) -> CGPoint {
                let n = CGPoint(x: p.x, y: 1 - p.y).applying(display)
                return CGPoint(x: n.x * viewport.width, y: n.y * viewport.height)
            }
            var found: [(Hand, CGPoint)] = []
            for r in results {
                guard let j = try? r.recognizedPoints(.all),
                      let thumb = j[.thumbTip], let index = j[.indexTip],
                      let wrist = j[.wrist], let middle = j[.middleMCP],
                      min(thumb.confidence, index.confidence, wrist.confidence, middle.confidence) > 0.4
                else { continue }
                let a = screen(thumb.location), b = screen(index.location)
                let w = screen(wrist.location), m = screen(middle.location)
                let size = max(hypot(w.x - m.x, w.y - m.y), 1)
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                found.append((Hand(point: mid, pinch: hypot(a.x - b.x, a.y - b.y) / size),
                              CGPoint(x: (w.x + m.x) / 2, y: (w.y + m.y) / 2)))
            }

            DispatchQueue.main.async {
                self.busy = false
                self.report(found, time: time, width: viewport.width)
            }
        }
    }

    private func report(_ found: [(Hand, CGPoint)], time: Double, width: CGFloat) {
        // Alkış: eller uzaktayken 0.5 sn içinde birleşirse
        if found.count == 2 {
            let d = hypot(found[0].1.x - found[1].1.x, found[0].1.y - found[1].1.y)
            if d > width * 0.35 { apartTime = time }
            if d < width * 0.18 && time - apartTime < 0.5 && time - clapTime > 1.5 {
                clapTime = time
                apartTime = 0
                onClap?()
            }
        }
        guard var hand = found.first?.0 else {
            misses += 1
            if misses > 5 { smooth = nil; onUpdate?(nil) }  // kısa kayıpları yok say
            return
        }
        misses = 0
        // Yavaş harekette titremeyi azalt, hızlı harekette gecikme
        if let s = smooth {
            let speed = hypot(hand.point.x - s.x, hand.point.y - s.y)
            let k = min(max(speed / 60, 0.2), 0.9)
            hand.point = CGPoint(x: s.x + (hand.point.x - s.x) * k,
                                 y: s.y + (hand.point.y - s.y) * k)
        }
        smooth = hand.point
        onUpdate?(hand)
    }
}
