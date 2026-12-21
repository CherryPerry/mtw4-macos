import CoreAudio
import Foundation
import IOBluetooth

public final class BluetoothLinkMonitor: NSObject {
    public var onDevicesChanged: (([PairedBluetoothDevice]) -> Void)?

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var audioDevicesListener: AudioObjectPropertyListenerBlock?
    private var started = false

    public override init() {
        super.init()
    }

    deinit {
        stop()
    }

    public func start() {
        guard !started else {
            publish()
            return
        }
        started = true
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(deviceConnected(_:device:))
        )
        // IOBluetooth connect notifications can miss TW 4 audio-link changes because
        // isConnected() stays false; republish when CoreAudio adds or removes devices.
        startAudioDeviceListener()
        publish()
    }

    public func stop() {
        connectNotification?.unregister()
        connectNotification = nil
        stopAudioDeviceListener()
        for notification in disconnectNotifications.values {
            notification.unregister()
        }
        disconnectNotifications.removeAll()
        started = false
    }

    public func publish() {
        let devices = PairedDevices.list()
        syncDisconnectObservers(devices)
        onDevicesChanged?(devices)
    }

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        AppLog.sessionNotice("Bluetooth connected name=\(device.name ?? "unknown") address=\(device.addressString ?? "")")
        DispatchQueue.main.async { [weak self] in
            self?.publish()
        }
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        AppLog.sessionNotice("Bluetooth disconnected name=\(device.name ?? "unknown") address=\(device.addressString ?? "")")
        DispatchQueue.main.async { [weak self] in
            self?.publish()
        }
    }

    private func syncDisconnectObservers(_ devices: [PairedBluetoothDevice]) {
        let addresses = Set(devices.map(\.address).filter { !$0.isEmpty })
        for address in disconnectNotifications.keys where !addresses.contains(address) {
            disconnectNotifications[address]?.unregister()
            disconnectNotifications[address] = nil
        }
        for device in devices where !device.address.isEmpty && disconnectNotifications[device.address] == nil {
            guard let ioDevice = PairedDevices.device(address: device.address) else { continue }
            disconnectNotifications[device.address] = ioDevice.register(
                forDisconnectNotification: self,
                selector: #selector(deviceDisconnected(_:device:))
            )
        }
    }

    private func startAudioDeviceListener() {
        guard audioDevicesListener == nil else { return }
        var property = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.publish()
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &property,
            DispatchQueue.main,
            listener
        )
        if status == noErr {
            audioDevicesListener = listener
        }
    }

    private func stopAudioDeviceListener() {
        guard let listener = audioDevicesListener else { return }
        var property = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &property,
            DispatchQueue.main,
            listener
        )
        audioDevicesListener = nil
    }
}
