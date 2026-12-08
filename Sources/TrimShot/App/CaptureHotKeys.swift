import AppKit
import Combine

/// Keeps the global capture shortcuts registered in sync with Settings.
@MainActor
final class CaptureHotKeys: ObservableObject {
    static let shared = CaptureHotKeys()

    /// Actions whose shortcut could not be registered (already taken by another app).
    @Published private(set) var failed: Set<CaptureAction> = []

    private var ids: [UInt32] = []
    private var paused = false
    private var observer: AnyCancellable?

    func start() {
        observer = AppSettings.shared.$hotKeys
            .dropFirst()
            .receive(on: DispatchQueue.main) // @Published fires before the value is stored
            .sink { [weak self] _ in self?.reload() }
        reload()
    }

    func reload() {
        ids.forEach { HotKeyManager.shared.unregister($0) }
        ids.removeAll()
        guard !paused else { return }
        var failures = Set<CaptureAction>()
        for action in CaptureAction.allCases where action.isAvailable {
            guard let hotKey = action.hotKey else { continue }
            if let id = HotKeyManager.shared.register(keyCode: hotKey.keyCode, modifiers: hotKey.carbonModifiers, handler: {
                CaptureCoordinator.shared.perform(action)
            }) {
                ids.append(id)
            } else {
                failures.insert(action)
            }
        }
        failed = failures
    }

    /// While a shortcut is being recorded, the current ones must not fire.
    func pause() {
        paused = true
        reload()
    }

    func resume() {
        paused = false
        reload()
    }
}
