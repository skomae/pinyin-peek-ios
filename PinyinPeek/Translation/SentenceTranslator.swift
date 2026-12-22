import Foundation

/// Something that can translate one Chinese sentence to English. The app
/// backs it with Apple's Translation framework (see `EnglishTranslator`);
/// tests back it with a stub, so the sequencing rules below are provable
/// without the framework.
protocol SentenceTranslator: AnyObject {
    func translate(_ text: String) async throws -> String
}

/// Translates sentences one at a time, publishing after each so the bar fills
/// in instead of arriving all at once.
///
/// Ported from skomae/pinyin-peek's `CameraViewModel.runSentenceTranslation`:
/// gaps already in memory come back free, a sentence the engine cannot answer
/// stays empty and the run goes on, and cancellation stops the run where it
/// stands. An engine given one complete sentence translates it far better
/// than the same text glued into a wall — that is the whole reason the
/// reading is split before this runs.
enum SentenceTranslation {

    static func run(
        sentences: [Sentence],
        translator: any SentenceTranslator,
        memory: TranslationMemory,
        onProgress: @escaping (_ index: Int, _ translation: String) -> Void
    ) async throws -> [String] {
        var out = [String](repeating: "", count: sentences.count)
        for (i, sentence) in sentences.enumerated() {
            try Task.checkCancellation()
            let text = sentence.text
            if let remembered = memory.get(text) {
                out[i] = remembered
                onProgress(i, remembered)
                continue
            }
            let english: String
            do {
                english = try await translator.translate(text)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A sentence the engine cannot answer says nothing; the run
                // goes on with the rest.
                english = ""
            }
            guard !english.isEmpty else { continue }
            memory.put(text, english)
            out[i] = english
            onProgress(i, english)
        }
        return out
    }
}