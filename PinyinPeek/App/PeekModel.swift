import CoreGraphics
import Foundation
import Observation
import UIKit

/// A whole-image reading: the sentences it was split into, and the translation
/// of each. `translations` runs parallel to `sentences`; an empty entry is a
/// sentence the engine has not answered for yet, so the bar can fill in one
/// sentence at a time instead of arriving all at once.
struct WholeImage {
    let sentences: [Sentence]
    let translations: [String]
}

/// The screen's state machine: what the camera shot, what was read off it, and
/// what has been translated.
///
/// Ported from skomae/pinyin-peek's `camera/CameraViewModel.kt` minus the
/// Android-only machinery. The stabilizer and the multi-pass reading ranking
/// belong to ML Kit's noisier output; Vision is deterministic for a given
/// crop, so one honest reading is the whole story. The rules that make the app
/// feel right are all here: the language and direction are pinned once per
/// selection, translations are cached so a re-read never blanks the bar, and a
/// whole-image reading is translated sentence by sentence.
@MainActor
@Observable
final class PeekModel {

    // MARK: Screen state

    private(set) var isPreview = true
    private(set) var isProcessing = false
    private(set) var captured: UIImage?
    /// The photo's pixels, top-left origin. Every box below lives in these.
    private(set) var capturedCG: CGImage?
    private(set) var imageBounds: CGRect = .null
    private(set) var hasSelection = false
    private(set) var selection: CGRect = .null
    private(set) var recognizedText = ""
    private(set) var words: [AnnotatedWord] = []
    private(set) var translation = ""
    private(set) var isTranslating = false
    /// The sentences of a whole-image reading and their translations. Nil for a selection.
    private(set) var wholeImage: WholeImage?
    /// EN style: translation captions over the photo instead of pinyin and glosses.
    private(set) var englishOverlay = false
    var statusMessage: String?

    // MARK: Held across reads

    /// What this selection is and which way it runs, decided once. Without it a
    /// look that reads differently could swap the pinyin direction or the
    /// translation engine mid-selection.
    let sourcePin = SourcePin()
    /// Translations already made, so re-reading costs nothing and never blanks
    /// the bar.
    let memory = TranslationMemory()

    let translator: EnglishTranslator
    let lexicon: Lexicon
    private let appleTranslator: AppleSentenceTranslator

    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var translateTask: Task<Void, Never>?
    @ObservationIgnored private var wholeMode = false
    @ObservationIgnored private var menuMode = false

    // The translator defaults inside the body: a default argument is evaluated
    // in a nonisolated context, and EnglishTranslator's init is main-actor.
    init(translator: EnglishTranslator? = nil, lexicon: Lexicon = .shared) {
        self.translator = translator ?? EnglishTranslator()
        self.lexicon = lexicon
        self.appleTranslator = AppleSentenceTranslator(translator: self.translator)
    }

    /// The confidence floor a quick look is read with: a block that barely
    /// cleared the detector is what blinks on the next pass. Mirrors Android's
    /// `INTERIM_MIN_CONFIDENCE`.
    static let interimMinConfidence: Float = 0.45

    // MARK: Photos

    /// Shows a photo as the frozen screen, so text can be boxed on it.
    func showPhoto(_ photo: UIImage) {
        cancelWork()
        sourcePin.clear()
        wholeMode = false
        captured = photo
        capturedCG = photo.cgImage
        if let cg = capturedCG {
            imageBounds = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        } else {
            imageBounds = .null
        }
        resetReading()
        isPreview = false
    }

    /// Opens a picture chosen in the photo picker.
    func openPhoto(_ photo: UIImage) {
        showPhoto(CameraController.upright(photo))
    }

    // MARK: Reading

    /// Reads the text in `rect`, which is in the photo's pixels.
    func readSelection(_ rect: CGRect) {
        guard capturedCG != nil, imageBounds.intersects(rect) else { return }
        scan(rect: rect.intersection(imageBounds) ?? rect, whole: englishOverlay)
    }

    /// Reads the entire photo instead of a selection: every line is recognised,
    /// the lines are split into sentences natively, and each sentence is
    /// translated on its own.
    func readWholeImage() {
        guard capturedCG != nil else { return }
        scan(rect: imageBounds, whole: true)
    }

    /// Reads the entire photo as a menu: the same scan, then the reading is
    /// pruned to the board — the stall around it is not menu — and the section
    /// headings get their native translation.
    func readMenu() {
        guard capturedCG != nil else { return }
        scan(rect: imageBounds, whole: true, menu: true)
    }

    /// Switches the overlay between pinyin and gloss annotations and translation
    /// captions over the photo. A read already on screen is taken again in the
    /// new style — a whole-image read keeps its menu pruning — so the toggle
    /// answers at once; the choice sticks for the reads that follow.
    func setEnglishOverlay(_ on: Bool) {
        guard englishOverlay != on else { return }
        englishOverlay = on
        guard capturedCG != nil else { return }
        if wholeImage != nil {
            scan(rect: imageBounds, whole: true, menu: menuMode)
        } else if hasSelection, !recognizedText.isEmpty {
            scan(rect: selection, whole: on)
        }
    }

    /// The shared scan behind both reads: recognises `rect` of the photo, pins
    /// what the text is made of, annotates it, and starts translating.
    private func scan(rect: CGRect, whole: Bool, menu: Bool = false) {
        // A new area means new labels and its own pinned language and direction.
        sourcePin.clear()
        cancelWork()
        wholeMode = whole
        menuMode = menu
        hasSelection = true
        selection = rect
        isProcessing = true
        recognizedText = ""
        words = []
        translation = ""
        isTranslating = false
        wholeImage = nil
        statusMessage = nil

        scanTask = Task { [weak self] in
            guard let self else { return }
            do {
                guard let cg = self.capturedCG else { self.isProcessing = false; return }
                let full = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
                let cropRect = rect.intersection(full).integral
                guard cropRect.width > 0, cropRect.height > 0,
                      let crop = cg.cropping(to: cropRect) else {
                    self.isProcessing = false
                    return
                }
                // The look the user waits for is read with a confidence floor.
                let first = try await VisionOcr.recognize(image: crop, minConfidence: Self.interimMinConfidence)
                try Task.checkCancellation()
                // Pinned before anything is drawn from it, and only once.
                self.pinFor(first)
                guard !first.text.isEmpty else {
                    self.isProcessing = false
                    return
                }
                // Glosses are drawn off the main thread; the dictionary is
                // bundled, so it is ready by the time a photo exists.
                let engine = await self.lexicon.engineWhenReady()
                let dx = rect.minX
                let dy = rect.minY
                let vertical = self.sourcePin.vertical
                let annotated: [AnnotatedWord] = await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        guard let engine else {
                            continuation.resume(returning: [])
                            return
                        }
                        continuation.resume(returning: WordAnnotator(breakdown: engine)
                            .annotate(lines: first.lines, dx: dx, dy: dy, vertical: vertical))
                    }
                }
                try Task.checkCancellation()
                self.show(first, words: annotated)
            } catch is CancellationError {
                // A newer selection replaced this one.
            } catch {
                self.isProcessing = false
                self.statusMessage = "Couldn't read that: \(error.localizedDescription)"
            }
        }
    }

    /// Pins the selection on its first reading; every later reading for it is a no-op.
    private func pinFor(_ reading: OcrResult) {
        guard !reading.text.isEmpty else { return }
        sourcePin.pin(text: reading.text, lineDirections: reading.lines.map { $0.vertical })
    }

    /// Puts a reading on screen and starts translating it.
    private func show(_ reading: OcrResult, words: [AnnotatedWord]) {
        isProcessing = false
        recognizedText = reading.text
        self.words = words
        if wholeMode {
            translateWhole(reading)
        } else {
            translateSelection(reading.text)
        }
    }

    // MARK: Translation

    /// Translates the selected passage. A line read again comes back from
    /// memory in the same frame, which is the whole point of the cache: no
    /// blank bar, no second wait.
    private func translateSelection(_ text: String) {
        translateTask?.cancel()
        if let remembered = memory.get(text) {
            translation = remembered
            isTranslating = false
            return
        }
        // Pinned once per selection: text that is not Chinese is not run
        // through a Chinese→English engine, and that choice cannot flip
        // halfway through.
        guard sourcePin.translates else {
            translation = text
            isTranslating = false
            return
        }
        isTranslating = true
        translateTask = Task { [weak self] in
            guard let self else { return }
            let english: String
            do {
                english = try await self.appleTranslator.translate(text)
            } catch is CancellationError {
                return
            } catch {
                self.statusMessage = "Translation failed: \(error.localizedDescription)"
                english = ""
            }
            guard !Task.isCancelled else { return }
            if !english.isEmpty { self.memory.put(text, english) }
            self.translation = english
            self.isTranslating = false
        }
    }

    /// Splits a whole-image reading into sentences and translates each one on
    /// its own: an engine given one complete sentence translates it far better
    /// than the same text glued into a wall. Sentences whose text did not
    /// change since the last reading keep their translations, so a better
    /// reading never blanks the bar.
    private func translateWhole(_ reading: OcrResult) {
        translateTask?.cancel()
        let base = menuMode ? MenuReader.read(reading.lines) : SentenceSplitter.split(reading.lines)
        let sentences = base.map { sentence in
            Sentence(text: sentence.text, box: sentence.box.offsetBy(dx: selection.minX, dy: selection.minY))
        }
        guard sourcePin.translates, !sentences.isEmpty else {
            translation = reading.text
            isTranslating = false
            return
        }
        // Menu mode: the section headings have a native translation — the engine
        // reads 包点 as "packet point" — and memory hands it to the runner for free.
        if menuMode {
            for sentence in sentences {
                if let english = MenuReader.headingTranslation(sentence.text) {
                    memory.put(sentence.text, english)
                }
            }
        }
        var seed = [String](repeating: "", count: sentences.count)
        if let current = wholeImage {
            for i in sentences.indices where i < current.sentences.count && i < current.translations.count {
                if current.sentences[i].text == sentences[i].text {
                    seed[i] = current.translations[i]
                }
            }
        }
        wholeImage = WholeImage(sentences: sentences, translations: seed)
        runSentenceTranslation(sentences: sentences, seed: seed)
    }

    /// Translates the sentences one at a time, publishing after each so the
    /// bar fills in instead of arriving all at once. Gaps already in memory
    /// come back free, and a sentence the engine cannot answer stays empty
    /// while the run goes on.
    private func runSentenceTranslation(sentences: [Sentence], seed: [String]) {
        translateTask?.cancel()
        isTranslating = true
        // Seeds are real translations keyed on the exact text; memory hands
        // them back for free, and the tested runner picks up the gaps.
        for (i, sentence) in sentences.enumerated() where !seed[i].isEmpty {
            memory.put(sentence.text, seed[i])
        }
        translateTask = Task { [weak self] in
            guard let self else { return }
            do {
                let out = try await SentenceTranslation.run(
                    sentences: sentences,
                    translator: self.appleTranslator,
                    memory: self.memory,
                    onProgress: { index, english in
                        // The bar fills in one sentence at a time.
                        Task { @MainActor in
                            guard let current = self.wholeImage, index < current.translations.count else { return }
                            var translations = current.translations
                            translations[index] = english
                            self.wholeImage = WholeImage(sentences: current.sentences, translations: translations)
                        }
                    })
                guard !Task.isCancelled else { return }
                // The finished list is authoritative; it also settles any
                // progress event still in flight.
                self.wholeImage = WholeImage(sentences: sentences, translations: out)
                self.isTranslating = false
            } catch is CancellationError {
                return
            } catch {
                self.isTranslating = false
                self.statusMessage = "Translation failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Lifecycle

    /// Sets the screen back to the camera.
    func retake() {
        cancelWork()
        sourcePin.clear()
        wholeMode = false
        captured = nil
        capturedCG = nil
        imageBounds = .null
        resetReading()
        hasSelection = false
        selection = .null
        isPreview = true
    }

    /// Drops the current reading but keeps the photo, back to "drag to select".
    func reselect() {
        cancelWork()
        sourcePin.clear()
        wholeMode = false
        resetReading()
        hasSelection = false
        selection = .null
    }

    private func resetReading() {
        recognizedText = ""
        words = []
        translation = ""
        isTranslating = false
        wholeImage = nil
        isProcessing = false
        statusMessage = nil
    }

    private func cancelWork() {
        scanTask?.cancel()
        scanTask = nil
        translateTask?.cancel()
        translateTask = nil
    }
}

/// The app's engine: Apple's on-device Translation, Chinese to English. Each
/// language pack downloads the first time it's needed (iOS asks first); after
/// that, translation works offline.
@MainActor
final class AppleSentenceTranslator: SentenceTranslator {
    private let translator: EnglishTranslator

    init(translator: EnglishTranslator) {
        self.translator = translator
    }

    func translate(_ text: String) async throws -> String {
        try await translator.translate(text, from: "zh", to: "en")
    }
}