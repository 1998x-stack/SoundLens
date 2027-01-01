import Foundation

public struct KeyLatch: Sendable {
    private var held = Set<UInt32>()
    public init() {}
    public mutating func handle(_ id: UInt32, down: Bool) -> Bool {
        if down { return held.insert(id).inserted }
        held.remove(id)
        return false
    }
}
