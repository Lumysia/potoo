import PotooAppModel
import SwiftUI

extension View {
    /// Keeps the device doing what the player started while Potoo is out of sight or the device
    /// would go to sleep: the games being prepared, which `downloads` lists.
    func keepsWorkGoing(_ downloads: DownloadsModel) -> some View {
        modifier(KeepsWorkGoing(downloads: downloads))
    }
}

private struct KeepsWorkGoing: ViewModifier {
    let downloads: DownloadsModel
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: downloads.tasks, initial: true) { _, tasks in WorkKeeper.shared.update(tasks) }
            .onChange(of: scenePhase) { WorkKeeper.shared.update(downloads.tasks) }
    }
}
