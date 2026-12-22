import SwiftUI
import UIKit

/// The app's one screen: camera or frozen photo, with the hidden translation
/// host always attached so requests can run.
struct RootView: View {
    @State private var model: PeekModel
    @State private var camera = CameraController()
    #if DEBUG
    /// Set when the launch hook opened a sample: the camera permission prompt
    /// would cover the frozen screen the hook exists to show.
    @State private var debugSampleMode = false
    #endif

    init() {
        _model = State(initialValue: PeekModel())
    }

    var body: some View {
        ZStack {
            if model.isPreview {
                CameraScreen(model: model, camera: camera)
            } else {
                FrozenScreen(model: model)
            }
            // The hidden host Apple's Translation framework needs: a session
            // only exists inside a view's `.translationTask`.
            TranslationHost(translator: model.translator)
        }
        .task {
            model.lexicon.prepare()
            #if DEBUG
            // Simulator verification hook: `-AppOpenSample` opens the bundled
            // menu photo as the frozen screen, `-AppAutoWhole` reads it whole
            // immediately — the same flow the on-device menu test drove on
            // Android. It runs before the camera permission ask so the prompt
            // cannot cover the screen the hook is there to show.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-AppOpenSample"),
               let url = Bundle.main.url(forResource: "menu-sample", withExtension: "jpg"),
               let image = UIImage(contentsOfFile: url.path) {
                debugSampleMode = true
                model.showPhoto(image)
                if arguments.contains("-AppAutoWhole") {
                    model.readWholeImage()
                }
                return
            }
            #endif
            if await CameraController.requestAccess(), model.isPreview {
                camera.start()
            } else if model.isPreview {
                model.statusMessage = "Pinyin Peek needs camera access to read text. Enable it in Settings → Privacy & Security → Camera; the photo picker works without it."
            }
        }
        .alert(model.statusMessage ?? "", isPresented: Binding(
            get: {
                #if DEBUG
                if debugSampleMode { return false }
                #endif
                return model.statusMessage != nil
            },
            set: { if !$0 { model.statusMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        }
    }
}