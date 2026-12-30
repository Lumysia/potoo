import PotooInterface

public func linkedEngines(at place: EnginePlace) -> EngineSet {
    #if ENGINE_NXNATIVE
    var set = EngineSet.nxnative(at: place)
    #else
    var set = EngineSet()
    #endif
    #if BUILD_HOSTS
    set.usesBuildHosts = true
    #endif
    return set
}
