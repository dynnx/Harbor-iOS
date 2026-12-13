import SwiftUI
import UIKit

/// Hosts the Metal layer mpv renders into.
struct PlayerSurface: UIViewRepresentable {
    let layer: MPVVideoLayer
    /// Called when the drawable's pixel size changed.
    var onResize: () -> Void = {}

    func makeUIView(context: Context) -> SurfaceView {
        let view = SurfaceView()
        view.onResize = onResize
        view.attach(layer)
        return view
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        view.onResize = onResize
        view.attach(layer)
    }

    final class SurfaceView: UIView {
        private weak var videoLayer: MPVVideoLayer?
        private var drawableSize = CGSize.zero
        var onResize: () -> Void = {}

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .black
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        func attach(_ layer: MPVVideoLayer) {
            guard videoLayer !== layer else { return }
            videoLayer?.removeFromSuperlayer()
            videoLayer = layer
            self.layer.addSublayer(layer)
            drawableSize = .zero
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let videoLayer else { return }
            // No implicit animation: the picture must track rotation frame by frame.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let scale = window?.screen.nativeScale ?? traitCollection.displayScale
            videoLayer.frame = bounds
            videoLayer.contentsScale = scale
            // Once MoltenVK has set a drawable size the layer stops tracking its bounds, so keep
            // it in step by hand and tell mpv to re-read it.
            let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
            if size.width > 1, size.height > 1, size != drawableSize {
                drawableSize = size
                videoLayer.drawableSize = size
                onResize()
            }
            CATransaction.commit()
        }
    }
}
