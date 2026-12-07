import CoreBluetooth
import Foundation

public final class BleGattServer: NSObject {
    public static let serviceUUID = CBUUID(string: "706F6B65-7061-6401-0000-000000000001")
    public static let inputCharUUID = CBUUID(string: "706F6B65-7061-6401-0000-000000000002")
    public static let controlCharUUID = CBUUID(string: "706F6B65-7061-6401-0000-000000000003")
    public static let previewCharUUID = CBUUID(string: "706F6B65-7061-6401-0000-000000000004")

    private var peripheralManager: CBPeripheralManager?
    private let queue = DispatchQueue(label: "com.pokepad.host.ble.gatt", qos: .userInteractive)

    private var inputChar: CBMutableCharacteristic?
    private var controlChar: CBMutableCharacteristic?
    private var previewChar: CBMutableCharacteristic?
    private var subscribedCentrals: [CBCentral] = []

    public var onInputPacket: ((Data) -> Void)?
    public var onControlPacket: ((Data) -> Void)?

    public func start() {
        if peripheralManager == nil {
            peripheralManager = CBPeripheralManager(delegate: self, queue: queue)
        }
    }

    public func stop() {
        peripheralManager?.stopAdvertising()
        peripheralManager?.removeAllServices()
    }

    public func notifyControl(_ data: Data) {
        guard let controlChar, !subscribedCentrals.isEmpty else { return }
        peripheralManager?.updateValue(data, for: controlChar, onSubscribedCentrals: subscribedCentrals)
    }

    public func notifyLowFpsPreview(_ jpegChunk: Data) {
        guard let previewChar, !subscribedCentrals.isEmpty else { return }
        peripheralManager?.updateValue(jpegChunk, for: previewChar, onSubscribedCentrals: subscribedCentrals)
    }

    private func setupService() {
        let input = CBMutableCharacteristic(
            type: Self.inputCharUUID,
            properties: [.writeWithoutResponse, .write],
            value: nil,
            permissions: [.writeable]
        )
        let control = CBMutableCharacteristic(
            type: Self.controlCharUUID,
            properties: [.write, .notify, .read],
            value: nil,
            permissions: [.readable, .writeable]
        )
        let preview = CBMutableCharacteristic(
            type: Self.previewCharUUID,
            properties: [.notify],
            value: nil,
            permissions: [.readable]
        )
        inputChar = input
        controlChar = control
        previewChar = preview

        let service = CBMutableService(type: Self.serviceUUID, primary: true)
        service.characteristics = [input, control, preview]
        peripheralManager?.add(service)
    }
}

extension BleGattServer: CBPeripheralManagerDelegate {
    public func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        if peripheral.state == .poweredOn {
            setupService()
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        if let error {
            HostLogger.shared.log("BLE GATT add service error: \(error.localizedDescription)", level: .error)
            return
        }
        peripheral.startAdvertising([
            CBAdvertisementDataServiceUUIDsKey: [Self.serviceUUID],
            CBAdvertisementDataLocalNameKey: "PokePad-BLE"
        ])
        HostLogger.shared.log("BLE GATT service active (Input + Control + Optional Preview)")
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        for req in requests {
            guard let data = req.value else { continue }
            if req.characteristic.uuid == Self.inputCharUUID {
                onInputPacket?(data)
            } else if req.characteristic.uuid == Self.controlCharUUID {
                onControlPacket?(data)
                peripheral.respond(to: req, withResult: .success)
            }
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        if !subscribedCentrals.contains(where: { $0.identifier == central.identifier }) {
            subscribedCentrals.append(central)
        }
    }

    public func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        subscribedCentrals.removeAll { $0.identifier == central.identifier }
    }
}
