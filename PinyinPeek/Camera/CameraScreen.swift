import PhotosUI
import SwiftUI
import UIKit

/// The camera screen: preview, shutter, lens choice, and the photo picker.
struct CameraScreen: View {
    let model: PeekModel
    let camera: CameraController
    @State private var pickerItem: PhotosPickerItem?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreviewView(layer: camera.previewLayer)
                .ignoresSafeArea()
            VStack {
                Spacer()
                HStack(spacing: 28) {
                    Menu {
                        ForEach(camera.lenses) { lens in
                            Button(lens.label) { camera.select(lens) }
                        }
                    } label: {
                        Image(systemName: "camera.rotate")
                            .font(.title2)
                            .padding(10)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    Button(action: shutter) {
                        Circle()
                            .fill(.white)
                            .frame(width: 68, height: 68)
                            .overlay(Circle().stroke(.white.opacity(0.4), lineWidth: 4))
                    }
                    .buttonStyle(.plain)
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.title2)
                            .padding(10)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                defer { pickerItem = nil }
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    model.openPhoto(image)
                } else {
                    model.statusMessage = "Couldn't open that picture"
                }
            }
        }
    }

    private func shutter() {
        guard camera.canCapture else {
            model.statusMessage = "The camera isn't ready yet. Check that Pinyin Peek has camera access (Settings → Privacy & Security → Camera), then reopen the app. The photo picker works without it."
            return
        }
        camera.capturePhoto { image in
            if let image {
                model.showPhoto(image)
            } else {
                model.statusMessage = "Couldn't take that shot"
            }
        }
    }
}