import Observation
import PotooInterface

/// Whether this device has a network, followed for as long as the app runs.
@Observable
public final class Connection {
    public private(set) var isOffline = false
    private let device: any DeviceStatus

    init(device: any DeviceStatus) {
        self.device = device
    }

    func follow() async {
        for await online in device.connectivity() { isOffline = !online }
    }
}
