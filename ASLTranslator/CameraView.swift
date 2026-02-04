import SwiftUI
import AVFoundation

final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
    }
}

struct CameraView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill

        applyOrientationAndMirroring(to: view.previewLayer)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        applyOrientationAndMirroring(to: uiView.previewLayer)
    }

    private func applyOrientationAndMirroring(to layer: AVCaptureVideoPreviewLayer) {
        guard let conn = layer.connection else { return }

        // Orientation
        if #available(iOS 17.0, *) {
            let angle: CGFloat = 90  // portrait
            if conn.isVideoRotationAngleSupported(angle) {
                conn.videoRotationAngle = angle
            }
        } else {
            if conn.isVideoOrientationSupported {
                conn.videoOrientation = .portrait
            }
        }

        // Mirroring (selfie preview)
        if conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = true
        }
    }
}
