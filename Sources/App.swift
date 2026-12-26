import SwiftUI
import ARKit
import WebKit

@main
struct KemalVRApp: App {
    var body: some Scene {
        WindowGroup {
            VRScreen().ignoresSafeArea().statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}

struct VRScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> VRController { VRController() }
    func updateUIViewController(_ c: VRController, context: Context) {}
}

/// Sol göz için çizilen her şeyi sağ göze kopyalar.
final class StereoView: UIView {
    override class var layerClass: AnyClass { CAReplicatorLayer.self }
    override func layoutSubviews() {
        super.layoutSubviews()
        let r = layer as! CAReplicatorLayer
        r.instanceCount = 2
        r.instanceTransform = CATransform3DMakeTranslation(bounds.width / 2, 0, 0)
    }
}

final class VRController: UIViewController, ARSessionDelegate {
    let stereo = StereoView()
    let eye = UIView()
    let camera = ARSCNView()
    let dim = UIView()
    let window3D = UIView()
    let bar = UILabel()
    let web: WKWebView = {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        return WKWebView(frame: .zero, configuration: c)
    }()
    let cursor = UIView()
    let hands = HandTracker()

    var anchor: simd_float3?
    var pinching = false
    var dragging = false
    var environment = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.addSubview(stereo)
        eye.clipsToBounds = true
        stereo.addSubview(eye)
        dim.backgroundColor = .black
        dim.alpha = 0

        window3D.bounds = CGRect(x: 0, y: 0, width: 480, height: 300)
        bar.frame = CGRect(x: 0, y: 0, width: 480, height: 30)
        bar.text = "  ≡  YouTube  (buradan tutup taşı)"
        bar.textColor = .white
        bar.backgroundColor = .darkGray
        web.frame = CGRect(x: 0, y: 30, width: 480, height: 270)
        window3D.addSubview(bar)
        window3D.addSubview(web)
        web.load(URLRequest(url: URL(string: "https://m.youtube.com")!))

        cursor.bounds = CGRect(x: 0, y: 0, width: 18, height: 18)
        cursor.layer.cornerRadius = 9
        cursor.isHidden = true

        [camera, dim, window3D, cursor].forEach { eye.addSubview($0) }

        hands.onUpdate = { [weak self] in self?.handle($0) }
        hands.onClap = { [weak self] in self?.nextEnvironment() }
        camera.session.delegate = self
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        stereo.frame = view.bounds
        eye.frame = CGRect(x: 0, y: 0, width: view.bounds.width / 2, height: view.bounds.height)
        camera.frame = eye.bounds
        dim.frame = eye.bounds
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true
        camera.session.run(ARWorldTrackingConfiguration())
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        hands.process(frame, viewport: eye.bounds.size)

        guard case .normal = frame.camera.trackingState else { return }
        let t = frame.camera.transform
        let position = simd_float3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        if anchor == nil {
            let forward = -simd_float3(t.columns.2.x, t.columns.2.y, t.columns.2.z)
            anchor = position + forward * 1.2
        }
        guard let a = anchor else { return }
        let local = t.inverse * simd_float4(a, 1)
        window3D.isHidden = local.z > -0.2
        if window3D.isHidden { return }
        window3D.center = frame.camera.projectPoint(a, orientation: .landscapeRight,
                                                    viewportSize: eye.bounds.size)
        let scale = CGFloat(min(max(0.75 / -local.z, 0.3), 1.5))
        window3D.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    func handle(_ hand: Hand?) {
        guard let hand = hand else {
            cursor.isHidden = true
            pinching = false
            dragging = false
            return
        }
        cursor.isHidden = false
        cursor.center = hand.point
        let wasPinching = pinching
        pinching = hand.pinch < (wasPinching ? 0.5 : 0.3)
        cursor.backgroundColor = pinching ? .systemGreen : .white

        let p = window3D.convert(hand.point, from: eye)
        if pinching && !wasPinching && !window3D.isHidden {
            if bar.frame.contains(p) {
                dragging = true
            } else if web.frame.contains(p) {
                let w = web.convert(p, from: window3D)
                web.evaluateJavaScript("document.elementFromPoint(\(w.x),\(w.y))?.click()")
            }
        }
        if !pinching { dragging = false }
        if dragging { move(to: hand.point) }
    }

    func move(to point: CGPoint) {
        guard let frame = camera.session.currentFrame, let a = anchor else { return }
        let t = frame.camera.transform
        let position = simd_float3(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        var plane = t
        plane.columns.3 = simd_float4(a, 1)
        // Kameraya dik düzlemde yeni konum
        let flat = simd_float4x4(plane.columns.0, plane.columns.2, -plane.columns.1, plane.columns.3)
        if let hit = frame.camera.unprojectPoint(point, ontoPlane: flat, orientation: .landscapeRight,
                                                 viewportSize: eye.bounds.size),
           simd_distance(hit, position) < 5 {
            anchor = hit
        }
    }

    func nextEnvironment() {
        environment = (environment + 1) % 3
        UIView.animate(withDuration: 0.4) {
            self.dim.alpha = [0, 0.6, 1][self.environment]
        }
    }
}
