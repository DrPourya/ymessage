package online.ymessage.link

import android.annotation.SuppressLint
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.BluetoothLeAdvertiser

/** Advertising on Android 6 and 7, which have no advertising sets. [onResult] gets null once on air, else the error code. */
@SuppressLint("MissingPermission")
class LegacyAdvertiser(private val onResult: (error: Int?) -> Unit) {
    private val callback = object : AdvertiseCallback() {
        override fun onStartSuccess(settings: AdvertiseSettings?) = onResult(null)
        override fun onStartFailure(errorCode: Int) = onResult(errorCode.takeIf { it != ADVERTISE_FAILED_ALREADY_STARTED })
    }

    fun start(advertiser: BluetoothLeAdvertiser, data: AdvertiseData) {
        val settings = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_LOW_LATENCY)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .setConnectable(true)
            .setTimeout(0)
            .build()
        advertiser.startAdvertising(settings, data, callback)
    }

    fun stop(advertiser: BluetoothLeAdvertiser) = advertiser.stopAdvertising(callback)
}
