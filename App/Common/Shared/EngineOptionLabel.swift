import PotooAppModel

extension EngineOption {
    var label: String {
        switch tag {
        case .host: String(localized: "\(name) (Host)", comment: "An engine version, marked as the one the build host builds with")
        case .newest: String(localized: "\(name) (Newest)", comment: "An engine version, marked as the newest there is")
        case nil: name
        }
    }
}
