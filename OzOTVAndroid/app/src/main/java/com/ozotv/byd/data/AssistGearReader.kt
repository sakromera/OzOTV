package com.ozotv.byd.data

import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.DeadObjectException
import android.os.RemoteException
import android.util.Log
import com.ozotv.byd.model.VehicleGear

/**
 * Asks the OzO Assist app for the gear when BYD doesn't let this app read it. OzO Assist reads the car again for every
 * call and answers "unknown" when it can't, so a missing, slow or failed answer always counts as not parked.
 */
internal class AssistGearReader(private val context: Context) {
    private var retryAtMs = 0L

    fun read(nowMs: Long): VehicleGear {
        if (nowMs < retryAtMs) return VehicleGear.UNKNOWN
        if (!isKnownApp()) {
            retryAtMs = nowMs + RETRY_MS
            return VehicleGear.UNKNOWN
        }
        val answer = try {
            // With an unstable client, OzO Assist being closed or updated doesn't also close OzOTV.
            context.contentResolver.acquireUnstableContentProviderClient(AUTHORITY)?.use { it.call("gear", null, null) }
        } catch (error: DeadObjectException) {
            null
        } catch (error: RemoteException) {
            null
        } catch (error: SecurityException) {
            Log.w(TAG, "OzO Assist refused the gear request")
            null
        } catch (error: IllegalArgumentException) {
            null
        }
        if (answer == null) retryAtMs = nowMs + RETRY_MS
        return VehicleGear.fromAssist(answer?.getString("gear"))
    }

    /** Checked for every reading, because another app could take over the name later and always report Park. */
    private fun isKnownApp(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        val packages = context.packageManager
        val provider = packages.resolveContentProvider(AUTHORITY, 0) ?: return false
        val isKnown = provider.packageName == PACKAGE &&
            packages.hasSigningCertificate(PACKAGE, CERTIFICATE.chunked(2).map { it.toInt(16).toByte() }.toByteArray(), PackageManager.CERT_INPUT_SHA256)
        if (!isKnown) Log.w(TAG, "Ignoring gear data from an app that isn't the known OzO Assist")
        return isKnown
    }

    private companion object {
        const val TAG = "OzOTVGear"
        const val PACKAGE = "ozo.assist"
        const val AUTHORITY = "ozo.assist.park"
        const val CERTIFICATE = "556aa091bdb7d0dd0bf1ba89704e34091db78da580a3c8c2df0da8847af6c21c"
        const val RETRY_MS = 3_000L
    }
}
