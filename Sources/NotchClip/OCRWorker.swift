import Foundation
import NotchClipCore
import Vision

/// Reads text out of images and screenshots once each, in the background, so search can find it.
@MainActor
final class OCRWorker {
    private let store: HistoryStore
    private var queue: [UUID] = []
    private var running = false

    init(store: HistoryStore) {
        self.store = store
    }

    func enqueue(_ item: ClipItem) {
        guard item.needsOCR, !queue.contains(item.id) else { return }
        queue.append(item.id)
        runNext()
    }

    /// Picks up anything that was never recognised, such as items from before an update.
    func enqueuePending() {
        for item in store.items.reversed() where item.needsOCR {
            enqueue(item)
        }
    }

    private func runNext() {
        guard !running, !queue.isEmpty else { return }
        let id = queue.removeFirst()
        guard let item = store.item(id), item.needsOCR, let url = store.fileURL(for: item) else {
            runNext()
            return
        }
        running = true
        Task {
            let text = await Task.detached(priority: .utility) {
                await OCREngine.recognizeText(at: url)
            }.value
            self.store.setOCRText(text, for: id)
            self.running = false
            self.runNext()
        }
    }
}

/// Vision text recognition: the fast pass first, the accurate pass only if that found nothing.
enum OCREngine {
    static func recognizeText(at url: URL) async -> String {
        for level in [RecognizeTextRequest.RecognitionLevel.fast, .accurate] {
            var request = RecognizeTextRequest()
            request.recognitionLevel = level
            request.usesLanguageCorrection = level == .accurate
            guard let observations = try? await request.perform(on: url, orientation: nil) else { continue }
            let lines = observations.compactMap { $0.topCandidates(1).first?.string }
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return "" // Ran, found nothing: don't try again.
    }
}
