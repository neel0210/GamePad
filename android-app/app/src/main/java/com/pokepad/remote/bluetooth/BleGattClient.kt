package com.pokepad.remote.bluetooth

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothSocket
import android.bluetooth.BluetoothStatusCodes
import android.content.Context
import android.os.Build
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.io.OutputStream
import java.util.UUID

class BleGattClient(private val context: Context) {
    companion object {
        val SERVICE_UUID: UUID = UUID.fromString("706F6B65-7061-6401-0000-000000000001")
        val INPUT_CHAR_UUID: UUID = UUID.fromString("706F6B65-7061-6401-0000-000000000002")
        val CONTROL_CHAR_UUID: UUID = UUID.fromString("706F6B65-7061-6401-0000-000000000003")
        val PREVIEW_CHAR_UUID: UUID = UUID.fromString("706F6B65-7061-6401-0000-000000000004")
        val RFCOMM_SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }

    private var gatt: BluetoothGatt? = null
    private var inputChar: BluetoothGattCharacteristic? = null
    private var controlChar: BluetoothGattCharacteristic? = null
    private var rfcommSocket: BluetoothSocket? = null
    private var rfcommOut: OutputStream? = null

    private val _isConnected = MutableStateFlow(false)
    val isConnected: StateFlow<Boolean> = _isConnected.asStateFlow()

    var onPreviewJpegReceived: ((ByteArray) -> Unit)? = null
    var onControlReceived: ((ByteArray) -> Unit)? = null

    @SuppressLint("MissingPermission")
    fun connectGatt(device: BluetoothDevice) {
        disconnect()
        gatt = device.connectGatt(context, false, object : BluetoothGattCallback() {
            override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH)
                    g.discoverServices()
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    _isConnected.value = false
                }
            }

            override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
                val svc = g.getService(SERVICE_UUID) ?: return
                inputChar = svc.getCharacteristic(INPUT_CHAR_UUID)
                controlChar = svc.getCharacteristic(CONTROL_CHAR_UUID)
                svc.getCharacteristic(PREVIEW_CHAR_UUID)?.let { g.setCharacteristicNotification(it, true) }
                controlChar?.let { g.setCharacteristicNotification(it, true) }
                _isConnected.value = inputChar != null
            }

            @Deprecated("Deprecated in API 33")
            override fun onCharacteristicChanged(g: BluetoothGatt, ch: BluetoothGattCharacteristic) {
                @Suppress("DEPRECATION")
                val data = ch.value ?: return
                if (ch.uuid == PREVIEW_CHAR_UUID) onPreviewJpegReceived?.invoke(data)
                else if (ch.uuid == CONTROL_CHAR_UUID) onControlReceived?.invoke(data)
            }
        }, BluetoothDevice.TRANSPORT_LE)
    }

    @SuppressLint("MissingPermission")
    fun connectRfcommFallback(adapter: BluetoothAdapter, address: String): Boolean {
        return runCatching {
            val device = adapter.getRemoteDevice(address)
            val sock = device.createRfcommSocketToServiceRecord(RFCOMM_SPP_UUID)
            sock.connect()
            rfcommSocket = sock
            rfcommOut = sock.outputStream
            _isConnected.value = true
            true
        }.getOrDefault(false)
    }

    @SuppressLint("MissingPermission")
    fun sendInputPacket(encryptedPacket: ByteArray): Boolean {
        val g = gatt
        val ch = inputChar
        if (g != null && ch != null) {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                g.writeCharacteristic(ch, encryptedPacket, BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE) == BluetoothStatusCodes.SUCCESS
            } else {
                @Suppress("DEPRECATION")
                ch.value = encryptedPacket
                @Suppress("DEPRECATION")
                ch.writeType = BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE
                @Suppress("DEPRECATION")
                g.writeCharacteristic(ch)
            }
        }
        val out = rfcommOut ?: return false
        return runCatching {
            out.write(encryptedPacket)
            true
        }.getOrDefault(false)
    }

    @SuppressLint("MissingPermission")
    fun disconnect() {
        runCatching { gatt?.disconnect(); gatt?.close() }
        runCatching { rfcommSocket?.close() }
        gatt = null
        inputChar = null
        controlChar = null
        rfcommSocket = null
        rfcommOut = null
        _isConnected.value = false
    }
}
