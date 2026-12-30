package io.github.dernanne.hippotrophy.rest

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.github.dernanne.hippotrophy.MainActivity
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.model.DurationText
import io.github.dernanne.hippotrophy.training.RestDisplay
import io.github.dernanne.hippotrophy.training.RestTimer
import java.time.Instant

/**
 * The rest on the lock screen, counted by the system, and an alarm at its end.
 * Neither needs the app to be running.
 */
class RestNotifications(private val context: Context) : RestDisplay {
    private val alarms = context.getSystemService(AlarmManager::class.java)
    private val notifications = context.getSystemService(NotificationManager::class.java)

    private var shown: RestTimer? = null

    init {
        notifications.createNotificationChannels(
            listOf(
                NotificationChannel(RUNNING, "Rest Running", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
                NotificationChannel(OVER, "Rest Over", NotificationManager.IMPORTANCE_HIGH).apply { enableVibration(true) },
            ),
        )
    }

    override fun show(rest: RestTimer?) {
        val last = shown
        shown = rest
        if (rest == null) {
            // Of a rest that ran out, the alarm is going off just now.
            if (last == null || last.isPaused || !last.isOver(Instant.now())) alarms.cancel(endIntent(null))
            notifications.cancel(RUNNING_ID)
            return
        }
        // A new rest: what the last one said is no longer true.
        notifications.cancel(OVER_ID)
        val now = Instant.now()
        val left = rest.remainingMillis(now)
        if (rest.isPaused || left <= 0) alarms.cancel(endIntent(null)) else alarms.wake(rest.endsAt, endIntent(rest))
        val builder = Notification.Builder(context, RUNNING).setSmallIcon(R.drawable.ic_timer).setContentIntent(openIntent(context))
            .setOngoing(true).setOnlyAlertOnce(true).setVisibility(Notification.VISIBILITY_PUBLIC).setCategory(Notification.CATEGORY_PROGRESS)
            .setContentTitle(if (rest.isPaused) "Paused · ${DurationText.of(rest.shownSeconds(now))}" else rest.kind.title)
            .setContentText(rest.shownExercise)
        if (rest.isPaused) {
            builder.setShowWhen(false)
        } else {
            builder.setShowWhen(true).setUsesChronometer(true)
                .setWhen(if (rest.countsUp) rest.startedAt.toEpochMilli() else rest.endsAt.toEpochMilli())
                .setChronometerCountDown(!rest.countsUp)
            // Gone at the end even if the alarm is late; the system would count on below zero.
            if (!rest.countsUp) builder.setTimeoutAfter(left.coerceAtLeast(1))
        }
        post(context, RUNNING_ID, builder.build())
    }

    /** The same intent for every rest, so that a new one replaces the last. */
    private fun endIntent(rest: RestTimer?): PendingIntent {
        val intent = Intent(context, RestEndReceiver::class.java)
        rest?.endMessage?.let { (title, text) -> intent.putExtra(TITLE, title).putExtra(TEXT, text) }
        return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    companion object {
        private const val RUNNING = "rest-running"
        private const val OVER = "rest-over"
        private const val RUNNING_ID = 1
        private const val OVER_ID = 2
        internal const val TITLE = "title"
        internal const val TEXT = "text"

        internal fun openIntent(context: Context): PendingIntent = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE,
        )

        fun mayPost(context: Context): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

        internal fun post(context: Context, id: Int, notification: Notification) {
            if (mayPost(context)) context.getSystemService(NotificationManager::class.java).notify(id, notification)
        }

        internal fun announce(context: Context, title: String, text: String) = post(
            context, OVER_ID,
            Notification.Builder(context, OVER).setSmallIcon(R.drawable.ic_timer).setContentIntent(openIntent(context)).setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PUBLIC).setCategory(Notification.CATEGORY_ALARM)
                .setContentTitle(title).setContentText(text).setTimeoutAfter(10 * 60 * 1000L).build(),
        )
    }
}

/** Goes off at [at], with the phone asleep too, and as exactly as the app may. */
internal fun AlarmManager.wake(at: Instant, intent: PendingIntent) {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || canScheduleExactAlarms()) {
        setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), intent)
    } else {
        setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), intent)
    }
}

/** The alarm at the end of a rest. */
class RestEndReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) =
        RestNotifications.announce(context, intent.getStringExtra(RestNotifications.TITLE) ?: "Rest Over", intent.getStringExtra(RestNotifications.TEXT).orEmpty())
}
