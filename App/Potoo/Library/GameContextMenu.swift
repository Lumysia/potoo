import PotooAppModel
import PotooInterface
import SwiftUI

extension View {
    func gameContextMenu(_ game: Game, primary: GameActions) -> some View {
        #if os(iOS)
        contentShape(.contextMenuPreview, .rect(cornerRadius: GameCover.defaultRadius, style: .continuous))
            .contextMenu { GameMenu(game: game, primary: primary) } preview: { GameMenuPreview(game: game) }
        #else
        contextMenu { GameMenu(game: game, primary: primary) }
        #endif
    }
}

#if os(iOS)
private struct GameMenuPreview: View {
    let game: Game
    @ScaledMetric(relativeTo: .largeTitle) private var side = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GameCover(game: game)
                .frame(width: side, height: side)
            Text(game.name)
                .font(.headline)
                .lineLimit(2)
                .frame(width: side, alignment: .leading)
        }
        .padding(12)
        .background(.background)
    }
}
#endif
