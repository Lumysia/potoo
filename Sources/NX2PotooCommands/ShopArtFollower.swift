import PotooBuildHost
import PotooHostBurrow

/// Gets the games' art from the shops on its own: a shop that is slow or out of reach holds up
/// neither the reading of the games nor the list of them.
struct ShopArtFollower {
    var pause: Duration = .seconds(1800)
    let service: BuildService
    let server: BuildHostServer

    func run() async {
        for await _ in service.shopArtWanted {
            while !Task.isCancelled {
                let isDone: Bool
                do {
                    isDone = try await service.findShopArt()
                } catch {
                    BuildHostServer.log("shop art not kept: \(error)")
                    isDone = false
                }
                await server.catalogChanged()
                if isDone { break }
                try? await Task.sleep(for: pause)
            }
        }
    }
}
