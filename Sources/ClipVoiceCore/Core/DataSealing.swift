import Foundation

/// Protects history data before it is written to disk. Called off the main thread.
public protocol DataSealing: Sendable {
    func seal(_ data: Data) throws -> Data
    func open(_ data: Data) throws -> Data
}

/// Writes data as it is.
public struct PlainSealer: DataSealing {
    public init() {}
    public func seal(_ data: Data) throws -> Data { data }
    public func open(_ data: Data) throws -> Data { data }
}
