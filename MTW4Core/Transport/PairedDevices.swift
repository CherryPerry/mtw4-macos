import CoreAudio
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
        let audioAddresses = connectedBluetoothAudioAddresses()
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
                isConnected: linkIsConnected(
                    ioConnected: device.isConnected(),
                    address: address,
                    audioAddresses: audioAddresses
                ),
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

    static func normalizeAddress(_ raw: String) -> String {
        raw.replacingOccurrences(of: ":", with: "-").uppercased()
    }

    static func addressFromAudioUID(_ uid: String) -> String? {
        let prefix = uid.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? uid
        let normalized = normalizeAddress(prefix)
        let parts = normalized.split(separator: "-")
        guard parts.count == 6, parts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) else {
            return nil
        }
        return normalized
    }

    // MOMENTUM TW 4 can be connected for A2DP/HFP while IOBluetoothDevice.isConnected()
    // still returns false. The main app opens RFCOMM only when the headset is already
    // connected, so treat a live CoreAudio Bluetooth device with this address as connected.
    static func linkIsConnected(ioConnected: Bool, address: String, audioAddresses: Set<String>) -> Bool {
        ioConnected || audioAddresses.contains(normalizeAddress(address))
    }

    // CoreAudio UIDs for Bluetooth endpoints look like "80-C3-BA-64-9A-03:output".
    static func connectedBluetoothAudioAddresses() -> Set<String> {
        var property = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size) == noErr else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        guard count > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &ids) == noErr else {
            return []
        }

        var addresses = Set<String>()
        for id in ids {
            guard isBluetoothTransport(id), isAlive(id), let uid = deviceUID(id), let address = addressFromAudioUID(uid) else {
                continue
            }
            addresses.insert(address)
        }
        return addresses
    }

    private static func isBluetoothTransport(_ id: AudioDeviceID) -> Bool {
        guard let transport = uint32Property(id, selector: kAudioDevicePropertyTransportType) else { return false }
        return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    private static func isAlive(_ id: AudioDeviceID) -> Bool {
        uint32Property(id, selector: kAudioDevicePropertyDeviceIsAlive) == 1
    }

    private static func uint32Property(_ id: AudioDeviceID, selector: AudioObjectPropertySelector) -> UInt32? {
        var property = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        let status = AudioObjectGetPropertyData(id, &property, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func deviceUID(_ id: AudioDeviceID) -> String? {
        var property = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &property, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeUnretainedValue() as String
    }
}
