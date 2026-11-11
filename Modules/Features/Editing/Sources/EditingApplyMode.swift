import Observation

@Observable @MainActor package final class EditingApplyMode {
    package var immediate: Bool {
        didSet { if immediate != oldValue { changed?(immediate) } }
    }
    @ObservationIgnored package var changed: ((Bool) -> Void)?

    package init(immediate: Bool = false) { self.immediate = immediate }
}
