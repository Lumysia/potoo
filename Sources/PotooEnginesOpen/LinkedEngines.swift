import PotooInterface

public func linkedEngines(at place: EnginePlace) -> EngineSet {
    #if ENGINE_NXNATIVE
    return .nxnative(at: place)
    #else
    return EngineSet()
    #endif
}
