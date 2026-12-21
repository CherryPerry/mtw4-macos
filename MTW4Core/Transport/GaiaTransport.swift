import Foundation

public protocol GaiaTransport: AnyObject {
    var onUnsolicited: ((GaiaPDU) -> Void)? { get set }
    var onClosed: (() -> Void)? { get set }

    func connect(address: String) async throws
    func request(_ request: ReadRequest) async throws -> GaiaPDU
    func write(_ request: WriteRequest) async throws -> GaiaPDU
    func disconnect()
}
