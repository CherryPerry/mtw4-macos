import Foundation

public enum Hex {
    public static func string(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    public static func string(_ bytes: [UInt8]) -> String {
        string(Data(bytes))
    }
}
