import Foundation
import Observation

/// The Chinese word stack — dictionary, segmentation, pinyin — loaded once and
/// shared.
///
/// The dictionary is bundled with the app (the same CC-CEDICT file
/// VoicePad uses), so there is nothing to download: the first read is already
/// annotated. Loading and first indexing happen off the main thread at launch;
/// a read that arrives before it is ready shows pinyin without glosses.
@Observable
final class Lexicon {

    static let shared = Lexicon()

    private(set) var engine: WordBreakdown?

    @ObservationIgnored private var loadTask: Task<WordBreakdown?, Never>?

    /// Starts loading if needed. Safe to call repeatedly.
    func prepare() {
        guard loadTask == nil else { return }
        loadTask = Task.detached(priority: .userInitiated) {
            guard let dictionary = BundledChineseDictionary.load() else { return nil }
            return WordBreakdown(dictionary: dictionary, usualReading: ChineseSegmenter.usualReading)
        }
    }

    /// The engine, waiting for the load if it is still running.
    func engineWhenReady() async -> WordBreakdown? {
        if let engine { return engine }
        prepare()
        let loaded = await loadTask?.value
        engine = loaded
        return loaded
    }
}