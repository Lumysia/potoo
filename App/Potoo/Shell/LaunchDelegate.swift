#if os(iOS)
import PotooSystem
import UIKit

final class LaunchDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        LiveSystemCalls.ofThisCopy?.install()
        return true
    }
}
#endif
