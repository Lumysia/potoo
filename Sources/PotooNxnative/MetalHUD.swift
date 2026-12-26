import Foundation

extension NxnativeRuntime {
    // Metal loads its HUD only if this is set when the process makes its first Metal device; each game's layer then shows or hides it.
    public static func prepareProcess() {
        #if os(iOS)
        setenv("MTL_HUD_ENABLED", "1", 0)
        setenv("MTL_HUD_HIDE_METALFX_METRICS", "1", 0)
        #endif
    }
}
