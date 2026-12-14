import SwiftUI

extension View {
    /// Sizes a sheet as a form on every platform. Without it a list inside a sheet on the Mac has
    /// no height of its own, and the sheet shrinks to its toolbar.
    func sheetSize() -> some View {
        presentationSizing(.form)
    }
}
