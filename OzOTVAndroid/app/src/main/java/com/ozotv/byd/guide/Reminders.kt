package com.ozotv.byd.guide

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.ozotv.byd.MainActivity
import com.ozotv.byd.R
import com.ozotv.byd.data.LocalStore
import com.ozotv.byd.l10n.L10n
import kotlinx.serialization.Serializable

@Serializable
data class ProgramReminder(
    val id: String,
    val accountKey: String,
    val profileId: String,
    val channelId: String,
    val channelName: String,
    val programTitle: String,
    val startEpochSec: Long
)

/** Notifies shortly before a programme starts, even when OzOTV isn't open. */
object Reminders {
    private const val CHANNEL = "programs"
    const val EXTRA_REMINDER = "reminder"

    fun needsPermission(context: Context) = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
        ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED

    /** Also called when the app starts, because Android forgets alarms when the device restarts. */
    fun schedule(context: Context, reminder: ProgramReminder) {
        val at = (reminder.startEpochSec - 120) * 1_000L
        // Inexact alarms need no special permission; a minute or two early or late is fine here.
        context.getSystemService(AlarmManager::class.java)
            ?.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, maxOf(at, System.currentTimeMillis() + 1_000L), alarm(context, reminder.id))
    }

    fun cancel(context: Context, id: String) {
        context.getSystemService(AlarmManager::class.java)?.cancel(alarm(context, id))
    }

    private fun alarm(context: Context, id: String) = PendingIntent.getBroadcast(
        context, id.hashCode(), Intent(context, ReminderReceiver::class.java).putExtra(EXTRA_REMINDER, id),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )

    internal fun show(context: Context, reminder: ProgramReminder, language: String) {
        if (needsPermission(context)) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, L10n.text("Program Reminders", language), NotificationManager.IMPORTANCE_HIGH)
        )
        val open = PendingIntent.getActivity(
            context, reminder.id.hashCode(),
            Intent(context, MainActivity::class.java).putExtra(EXTRA_REMINDER, reminder.id).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        manager.notify(
            reminder.id.hashCode(),
            NotificationCompat.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(reminder.programTitle).setContentText(L10n.text("Starting now on {1}", language, reminder.channelName))
                .setContentIntent(open).setAutoCancel(true).setPriority(NotificationCompat.PRIORITY_HIGH).build()
        )
    }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(Reminders.EXTRA_REMINDER) ?: return
        val store = LocalStore(context.applicationContext)
        val reminder = store.loadReminders().firstOrNull { it.id == id } ?: return
        val settings = store.loadSettings()
        // A Kids profile must not see what someone else asked to be reminded of.
        val isKids = store.loadUserProfiles().firstOrNull { it.id == settings.activeProfileId }?.isKids ?: true
        if (isKids && reminder.profileId != settings.activeProfileId) return
        Reminders.show(context, reminder, L10n.resolve(settings.appLanguage))
    }
}
