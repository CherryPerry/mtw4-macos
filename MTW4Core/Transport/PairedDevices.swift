import Foundation
import IOBluetooth

public struct PairedBluetoothDevice: Identifiable, Hashable {
    public var id: String
    public var name: String
    public var address: String
    public var isConnected: Bool
    public var looksLikeTW4: Bool

    public init(id: String, name: String, address: String, isConnected: Bool, looksLikeTW4: Bool) {
        self.id = id
        self.name = name
        self.address = address
        self.isConnected = isConnected
        self.looksLikeTW4 = looksLikeTW4
    }
}

public enum PairedDevices {
    public static func list() -> [PairedBluetoothDevice] {
        let devices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        var seen = Set<String>()
        return devices.compactMap { device in
            let name = device.name ?? "Unknown"
            let address = device.addressString ?? ""
            let id = address.isEmpty ? name : address
            guard seen.insert(id).inserted else { return nil }
            return PairedBluetoothDevice(
                id: id,
                name: name,
                address: address,
                isConnected: device.isConnected(),
                looksLikeTW4: looksLikeTW4(name: name)
            )
        }
        .sorted { lhs, rhs in
            if lhs.looksLikeTW4 != rhs.looksLikeTW4 { return lhs.looksLikeTW4 && !rhs.looksLikeTW4 }
            if lhs.isConnected != rhs.isConnected { return lhs.isConnected && !rhs.isConnected }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public static func looksLikeTW4(name: String) -> Bool {
        name.localizedCaseInsensitiveContains("MOMENTUM TW 4")
            || name.localizedCaseInsensitiveContains("MTW4")
    }

    public static func connectedTW4(in devices: [PairedBluetoothDevice]) -> PairedBluetoothDevice? {
        devices.first(where: { $0.looksLikeTW4 && $0.isConnected })
    }

    public static func preferredTW4(in devices: [PairedBluetoothDevice]) -> PairedBluetoothDevice? {
        connectedTW4(in: devices) ?? devices.first(where: \.looksLikeTW4)
    }

    public static func device(address: String) -> IOBluetoothDevice? {
        IOBluetoothDevice(addressString: address)
    }
}
