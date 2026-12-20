import Foundation
import IOBluetooth

public final class BluetoothLinkMonitor: NSObject {
    public var onDevicesChanged: (([PairedBluetoothDevice]) -> Void)?

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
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
        publish()
    }

    public func stop() {
        connectNotification?.unregister()
        connectNotification = nil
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
}
