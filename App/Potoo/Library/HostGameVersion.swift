import PotooInterface

extension HostGame.Version {
    var shown: String {
        guard let display else { return "\(number)" }
        return String(localized: "\(display) (\(String(number)))")
    }
}
