import BurrowCore

/// One change to Burrow's options after the other, since each starts from what the one before left.
final class NetworkOptionChanges {
    private var last: Task<Void, Never>?

    func make(on burrow: Burrow, _ edit: @escaping (inout NetworkOptions) -> Void) async -> Result<NetworkOptions, BurrowError> {
        let before = last
        let change = Task { () -> Result<NetworkOptions, BurrowError> in
            await before?.value
            let known = await burrow.network.settings().options
            var options = known
            edit(&options)
            guard options != known else { return .success(known) }
            do throws(BurrowError) {
                try await burrow.network.update(options)
                return .success(options)
            } catch {
                return .failure(error)
            }
        }
        last = Task { _ = await change.value }
        return await change.value
    }
}
