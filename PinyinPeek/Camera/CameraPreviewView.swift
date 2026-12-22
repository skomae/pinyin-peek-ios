import AVFoundation
import SwiftUI
import UIKit

/// Shows the live camera preview.
struct CameraPreviewView: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.backgroundColor = .black
        view.previewLayer = layer
        view.layer.addSublayer(layer)
        layer.frame = view.bounds
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.previewLayer = layer
        layer.frame = uiView.bounds
        orientPreview(layer)
    }

    final class PreviewUIView: UIView {
        var previewLayer: AVCaptureVideoPreviewLayer?

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let previewLayer else { return }
            previewLayer.frame = bounds
            orientPreview(previewLayer)
        }
    }
}

/// Portrait: the session runs landscape, the screen is not.
private func orientPreview(_ layer: AVCaptureVideoPreviewLayer) {
    guard let connection = layer.connection, connection.videoRotationAngle != 90 else { return }
    connection.videoRotationAngle = 90
}