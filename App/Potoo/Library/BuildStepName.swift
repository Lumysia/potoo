import SwiftUI

extension Text {
    init(buildStep name: String) {
        self.init(LocalizedStringKey(name), tableName: "BuildSteps")
    }
}
