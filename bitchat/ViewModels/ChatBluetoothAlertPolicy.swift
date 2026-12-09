import CoreBluetooth
import Foundation

struct ChatBluetoothAlertUpdate: Equatable {
    let isPresented: Bool
    let message: String?
}

enum ChatBluetoothAlertPolicy {
    static func update(for state: CBManagerState) -> ChatBluetoothAlertUpdate {
        switch state {
        case .poweredOff:
            ChatBluetoothAlertUpdate(
                isPresented: true,
                message: String(localized: "content.alert.bluetooth_required.off", comment: "Message shown when Bluetooth is turned off")
            )
        case .unauthorized:
            ChatBluetoothAlertUpdate(
                isPresented: true,
                message: String(localized: "content.alert.bluetooth_required.permission", comment: "Message shown when Bluetooth permission is missing")
            )
        case .unsupported:
            #if targetEnvironment(simulator)
            // The simulator has no CoreBluetooth hardware. Keep non-Bluetooth
            // flows such as the Monero wallet usable without a blocking alert.
            ChatBluetoothAlertUpdate(isPresented: false, message: nil)
            #else
            ChatBluetoothAlertUpdate(
                isPresented: true,
                message: String(localized: "content.alert.bluetooth_required.unsupported", comment: "Message shown when the device lacks Bluetooth support")
            )
            #endif
        case .poweredOn:
            ChatBluetoothAlertUpdate(isPresented: false, message: "")
        case .unknown, .resetting:
            ChatBluetoothAlertUpdate(isPresented: false, message: nil)
        @unknown default:
            ChatBluetoothAlertUpdate(isPresented: false, message: nil)
        }
    }
}
