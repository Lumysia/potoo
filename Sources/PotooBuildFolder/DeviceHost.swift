import PotooInterface

public protocol DeviceHost: BuildServiceClient {
    func serves(_ host: PersonRef) -> Bool

    func hasAsked(_ request: BuildRequestID) async -> Bool
}
