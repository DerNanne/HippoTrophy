package io.github.dernanne.hippotrophy.rest

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.github.dernanne.hippotrophy.HippoTrophyApp
import io.github.dernanne.hippotrophy.MainActivity
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.model.DurationText
import io.github.dernanne.hippotrophy.training.Alerts
import io.github.dernanne.hippotrophy.training.SetClock
import io.github.dernanne.hippotrophy.training.TrainingAlerts
import io.github.dernanne.hippotrophy.training.WorkoutIdle
import java.time.Instant
import kotlinx.coroutines.launch

/**
 * The clock of a set on the lock screen, counted by the system, and alarms for
 * the planned time and for what is asked when nobody goes on. None of it needs
 * the app to be running. With the app open it asks itself.
 */
class TrainingNotifications(private val context: Context) : TrainingAlerts {
    private val alarms = context.getSystemService(AlarmManager::class.java)
    private val notifications = context.getSystemService(NotificationManager::class.java)

    init {
        notifications.createNotificationChannels(
            listOf(
                NotificationChannel(RUNNING, "Clock Running", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
                NotificationChannel(REACHED, "Planned Time Reached", NotificationManager.IMPORTANCE_HIGH).apply { enableVibration(true) },
                NotificationChannel(QUESTIONS, "Still Training?", NotificationManager.IMPORTANCE_HIGH).apply { enableVibration(true) },
            ),
        )
    }

    override fun show(alerts: Alerts?) {
        val clock = alerts?.clock
        val now = Instant.now()
        showClock(clock, alerts?.exercise.orEmpty(), now)
        val planned = clock?.plannedSeconds
        set(
            Alarm.Reached, clock?.plannedEnd, now,
            Words("${DurationText.of(planned ?: 0)} Reached", "${alerts?.exercise} goes on until you tap Done."),
        )
        set(
            Alarm.StillGoing, clock?.asksAt, now,
            Words("${alerts?.exercise}: Still Going?", clock?.question(clock.asksAtSeconds).orEmpty(), clock?.setId),
        )
        set(
            Alarm.StillTraining, alerts?.idleSince?.plus(WorkoutIdle.asksAfter), now,
            Words("Still Training?", "Nothing has changed in your workout for an hour. Without an answer it ends with your last set."),
        )
    }

    private fun showClock(clock: SetClock?, exercise: String, now: Instant) {
        if (clock == null) return notifications.cancel(RUNNING_ID)
        val planned = clock.plannedSeconds?.let { "of ${DurationText.of(it)}" }
        val builder = Notification.Builder(context, RUNNING).setSmallIcon(R.drawable.ic_timer).setContentIntent(RestNotifications.openIntent(context))
            .setOngoing(true).setOnlyAlertOnce(true).setVisibility(Notification.VISIBILITY_PUBLIC).setCategory(Notification.CATEGORY_PROGRESS)
            .setContentTitle(if (clock.isPaused) "Paused · ${DurationText.of(clock.shownSeconds(now))}" else exercise)
            .setContentText(listOfNotNull(exercise.takeIf { clock.isPaused }, planned).joinToString(" · "))
        if (clock.isPaused) builder.setShowWhen(false)
        else builder.setShowWhen(true).setUsesChronometer(true).setWhen(clock.countsFrom(now).toEpochMilli())
        RestNotifications.post(context, RUNNING_ID, builder.build())
    }

    /** [setId] is the set an answer is about. */
    private class Words(val title: String, val text: String, val setId: String? = null)

    /** Set anew with every change. What the last one said is no longer true then, unless its time has come. */
    private fun set(alarm: Alarm, at: Instant?, now: Instant, words: Words) {
        val intent = PendingIntent.getBroadcast(
            context, 0,
            Intent(context, TrainingAlarmReceiver::class.java).setAction(alarm.name).putExtra(TITLE, words.title).putExtra(TEXT, words.text).putExtra(SET, words.setId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        if (at != null && at <= now) return
        notifications.cancel(alarm.notification)
        if (at == null) alarms.cancel(intent) else alarms.wake(at, intent)
    }

    internal enum class Alarm(val notification: Int, val channel: String, val answers: List<Answer>) {
        Reached(4, REACHED, emptyList()),
        StillGoing(5, QUESTIONS, listOf(Answer.KeepGoing, Answer.DoneNow, Answer.SetTime)),
        StillTraining(6, QUESTIONS, listOf(Answer.StillTraining, Answer.Finish)),
    }

    internal enum class Answer(val title: String) {
        KeepGoing("Keep Going"), DoneNow("Done Now"),

        /** In the app, which asks for the time. */
        SetTime("Set Time…"),
        StillTraining("Still Training"), Finish("Finish Workout"),
    }

    companion object {
        private const val RUNNING = "clock-running"
        private const val REACHED = "clock-reached"
        private const val QUESTIONS = "training-questions"
        private const val RUNNING_ID = 3
        internal const val TITLE = "title"
        internal const val TEXT = "text"
        internal const val SET = "set"

        /** Whether the app is on screen, and says itself what there is to ask. */
        var isAppOpen = false

        /** Set by Set Time… in the notification: the app opens with the time to pick. */
        const val PICKS_TIME = "picksTime"

        fun closeQuestion(context: Context) = context.getSystemService(NotificationManager::class.java).cancel(Alarm.StillGoing.notification)

        internal fun announce(context: Context, alarm: Alarm, intent: Intent) {
            if (alarm.answers.isNotEmpty() && isAppOpen) return
            val builder = Notification.Builder(context, alarm.channel).setSmallIcon(R.drawable.ic_timer).setContentIntent(RestNotifications.openIntent(context)).setAutoCancel(true)
                .setVisibility(Notification.VISIBILITY_PUBLIC).setCategory(Notification.CATEGORY_ALARM)
                .setContentTitle(intent.getStringExtra(TITLE)).setContentText(intent.getStringExtra(TEXT))
                .setStyle(Notification.BigTextStyle().bigText(intent.getStringExtra(TEXT)))
            if (alarm.answers.isEmpty()) builder.setTimeoutAfter(10 * 60 * 1000L)
            alarm.answers.forEach { builder.addAction(Notification.Action.Builder(null, it.title, answerIntent(context, it, intent.getStringExtra(SET))).build()) }
            RestNotifications.post(context, alarm.notification, builder.build())
        }

        private fun answerIntent(context: Context, answer: Answer, setId: String?): PendingIntent {
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            if (answer == Answer.SetTime) {
                val open = Intent(context, MainActivity::class.java).setAction(PICKS_TIME).putExtra(SET, setId).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
                return PendingIntent.getActivity(context, 0, open, flags)
            }
            return PendingIntent.getBroadcast(context, 0, Intent(context, TrainingAnswerReceiver::class.java).setAction(answer.name).putExtra(SET, setId), flags)
        }
    }
}

/** An alarm of the clock or of a workout nobody goes on with. */
class TrainingAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        TrainingNotifications.Alarm.entries.find { it.name == intent.action }?.let { TrainingNotifications.announce(context, it, intent) }
    }
}

/** An answer given in the notification. The app may have been started for it. */
class TrainingAnswerReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val answer = TrainingNotifications.Answer.entries.find { it.name == intent.action } ?: return
        val app = context.applicationContext as HippoTrophyApp
        val pending = goAsync()
        app.scope.launch {
            try {
                answer(app, answer, intent.getStringExtra(TrainingNotifications.SET))
            } finally {
                pending.finish()
            }
        }
        // Either way the question is over.
        val notifications = context.getSystemService(NotificationManager::class.java)
        TrainingNotifications.Alarm.entries.filter { answer in it.answers }.forEach { notifications.cancel(it.notification) }
    }

    private suspend fun answer(app: HippoTrophyApp, answer: TrainingNotifications.Answer, setId: String?) {
        val training = app.services.training
        training.awaitRestored()
        // About a clock that is over by now, there is nothing left to say.
        val isAsked = training.running.value?.clock?.setId == setId
        when (answer) {
            TrainingNotifications.Answer.KeepGoing -> if (isAsked) training.keepGoing()
            TrainingNotifications.Answer.DoneNow -> if (isAsked) training.finishClock()
            TrainingNotifications.Answer.StillTraining -> training.stillTraining()
            TrainingNotifications.Answer.Finish -> training.finishForgotten()
            TrainingNotifications.Answer.SetTime -> {}
        }
        training.keepNow()
    }
}
