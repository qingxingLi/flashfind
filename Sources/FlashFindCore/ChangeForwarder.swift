import Combine

@MainActor
public final class ChangeForwarder {
    private let sink: () -> Void
    private var cancellables: [AnyCancellable] = []

    public init(sink: @escaping () -> Void) { self.sink = sink }

    public func forward(_ source: some ObservableObject) {
        source.objectWillChange
            .sink { [weak self] _ in self?.sink() }
            .store(in: &cancellables)
    }

    public var forwardedCount: Int { cancellables.count }
}
