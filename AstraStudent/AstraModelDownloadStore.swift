import SwiftUI

/// One download for the whole process, independent of chat and tab lifetimes.
@MainActor
final class AstraModelDownloadStore: ObservableObject {
    static let shared = AstraModelDownloadStore()
    @Published private(set) var installed = AstraLocalModel.installed
    @Published private(set) var downloading = false
    @Published private(set) var percent: Int? = 0
    @Published private(set) var verifying = false
    @Published var error: String?
    private var task: Task<Void, Never>?
    private var generation = UUID()

    private init() {}

    func refreshInstalled() {
        if !downloading { installed = AstraLocalModel.installed }
    }

    func start() {
        guard task == nil, !installed else { return }
        downloading = true; error = nil; percent = 0; verifying = false
        let id = UUID(); generation = id
        task = Task {
            defer { downloading = false; task = nil; generation = UUID() }
            do {
                try await AstraLocalModel.install { [weak self] phase in
                    Task { @MainActor in
                        guard let self, self.downloading, self.generation == id else { return }
                        switch phase {
                        case .downloading(let fraction):
                            guard !self.verifying else { return }
                            let p = fraction.map { min(100, max(0, Int(($0 * 100).rounded(.down)))) }
                            if let p, let previous = self.percent, p < previous { return }
                            if self.percent != p { self.percent = p }
                        case .verifying:
                            self.percent = 100; self.verifying = true
                        }
                    }
                }
                installed = AstraLocalModel.installed
            } catch is CancellationError {
                installed = AstraLocalModel.installed
            } catch {
                self.error = error.localizedDescription
                installed = AstraLocalModel.installed
            }
        }
    }

    func cancel() { task?.cancel() }

    func remove() throws {
        guard !downloading else { return }
        try AstraLocalModel.remove()
        installed = false; percent = 0; verifying = false; error = nil
    }
}
