package com.ozotv.byd.data

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import com.ozotv.byd.model.VehicleGear
import java.lang.reflect.Method

internal class BydGearReader private constructor(private val device: Any, private val getter: Method) {
    fun read(): VehicleGear = VehicleGear.fromDiLink5(getter.invoke(device) as? Int)

    companion object {
        private const val TAG = "OzOTVGear"
        private const val PERMISSION = "android.permission.BYDAUTO_GEARBOX_GET"

        fun open(context: Context): BydGearReader? {
            val model = "${Build.MODEL} ${Build.PRODUCT}"
            if (!Regex("dilink\\s*5", RegexOption.IGNORE_CASE).containsMatchIn(model)) {
                Log.i(TAG, "No supported vehicle gear reader for this device")
                return null
            }
            if (context.checkSelfPermission(PERMISSION) != PackageManager.PERMISSION_GRANTED) {
                Log.w(TAG, "BYD did not grant read-only gearbox access; Park cannot be verified")
                return null
            }
            try {
                // The OEM class is provided by DiLink, not the standard Android SDK.
                val api = Class.forName("android.hardware.bydauto.gearbox.BYDAutoGearboxDevice")
                val device = api.getMethod("getInstance", Context::class.java).invoke(null, context)
                if (device != null) return BydGearReader(device, api.getMethod("getGearboxAutoModeType"))
                Log.w(TAG, "BYD gearbox service is unavailable")
            } catch (error: ReflectiveOperationException) {
                Log.w(TAG, "BYD gearbox API unavailable: ${error.javaClass.simpleName}")
            } catch (error: SecurityException) {
                Log.w(TAG, "BYD blocked the gearbox API")
            } catch (error: LinkageError) {
                Log.w(TAG, "BYD gearbox API incompatible: ${error.javaClass.simpleName}")
            }
            return null
        }
    }
}
