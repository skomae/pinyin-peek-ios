import Foundation

/// Translations already made, keyed on the exact source string.
///
/// Ported from skomae/pinyin-peek's `translation/TranslationMemory.kt`:
/// re-reading an area usually reads most of the same sentences, so without
/// this the same sentence goes to the engine over and over — and while it
/// does, the footer is blank or half-filled for that long. A hit is free and
/// lands in the same frame. Access-ordered, so the least recently used
/// sentence is the one that goes.
final class TranslationMemory {

    private let capacity: Int
    private var entries: [String: String] = [:]
    /// Access order, least recently used first.
    private var order: [String] = []

    init(capacity: Int = 64) {
        self.capacity = capacity
    }

    func get(_ source: String) -> String? {
        guard let value = entries[source] else { return nil }
        order.removeAll { $0 == source }
        order.append(source)
        return value
    }

    func put(_ source: String, _ translation: String) {
        guard !source.trimmingCharacters(in: .whitespaces).isEmpty,
              !translation.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        entries[source] = translation
        order.removeAll { $0 == source }
        order.append(source)
        while order.count > capacity {
            let eldest = order.removeFirst()
            entries.removeValue(forKey: eldest)
        }
    }

    func clear() {
        entries.removeAll()
        order.removeAll()
    }

    var size: Int { entries.count }
}