import UIKit
import AVFoundation

// Experimental UIKit surface. Call from main thread; connection changes
// must be dispatched by the capture engine onto its serial session queue.
@MainActor final class PreviewSurface: UIView {
    let preview = AVCaptureVideoPreviewLayer()
    private let maskLayer = CALayer()
    private var maskKey: String?
    private(set) var mode: PreviewMode = .full
    var onPreviewEnabled: ((Bool) -> Void)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        preview.videoGravity = .resizeAspect
        layer.addSublayer(preview); layer.addSublayer(maskLayer)
        maskLayer.magnificationFilter = .nearest; maskLayer.minificationFilter = .nearest
        maskLayer.contentsGravity = .resize
        isOpaque = true
    }
    required init?(coder: NSCoder) { fatalError("Programmatic only") }
    func apply(_ next: PreviewMode) {
        // Frozen requires a real snapshot pipeline; do not fake a frozen image.
        guard next != .frozen else { return }
        mode = next
        onPreviewEnabled?(next != .off)
        preview.isHidden = next == .off
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let factor: CGFloat = mode == .reduced ? 0.6 : 1
        let size = CGSize(width: bounds.width * factor, height: bounds.height * factor)
        let r = CGRect(x: bounds.midX-size.width/2, y: bounds.midY-size.height/2, width: size.width, height: size.height)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        preview.frame = r
        maskLayer.frame = r
        if mode == .sparse50 || mode == .sparse75 {
            let scale = window?.windowScene?.screen.scale ?? traitCollection.displayScale
            maskLayer.contentsScale = scale
            let w = Int((r.width*scale).rounded()), h = Int((r.height*scale).rounded())
            let key = "\(w)x\(h)-\(mode.rawValue)"
            if maskKey != key {
                maskLayer.contents = Self.mask(width: w, height: h, sparse75: mode == .sparse75)
                maskKey = key
            }
        } else { maskLayer.contents = nil; maskKey = nil }
        CATransaction.commit()
    }
    // Static one-time raster for layout/mode changes, not per frame. Physical
    // pixel mapping and compositor cost must be checked on real hardware.
    static func mask(width: Int, height: Int, sparse75: Bool) -> CGImage? {
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width*height*4)
        for y in 0..<height { for x in 0..<width {
            let black = sparse75 ? !(x.isMultiple(of:2) && y.isMultiple(of:2)) : (x+y).isMultiple(of:2)
            bytes[(y*width+x)*4+3] = black ? 255 : 0
        }}
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent:8, bitsPerPixel:32, bytesPerRow:width*4, space:CGColorSpaceCreateDeviceRGB(), bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedLast.rawValue), provider:provider, decode:nil, shouldInterpolate:false, intent:.defaultIntent)
    }
}

@MainActor final class BrightnessSession {
    private weak var screen: UIScreen?
    private var original: CGFloat?
    private var originalIdle: Bool?
    func begin(on screen: UIScreen) {
        guard original == nil else { return }
        self.screen = screen; original = screen.brightness
        originalIdle = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
    }
    func apply(_ level: Double) {
        guard original != nil, level.isFinite else { return }
        screen?.brightness = CGFloat(min(1,max(0,level)))
    }
    // Owner must invoke on stop, interruption, and scene leaving foreground.
    func restore() {
        if let original { screen?.brightness = original }
        if let originalIdle { UIApplication.shared.isIdleTimerDisabled = originalIdle }
        original = nil; originalIdle = nil; screen = nil
    }
}
