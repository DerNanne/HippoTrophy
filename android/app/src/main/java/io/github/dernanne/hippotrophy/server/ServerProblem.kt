package io.github.dernanne.hippotrophy.server

import io.github.dernanne.hippotrophy.sync.DocumentMerge
import io.github.dernanne.hippotrophy.sync.StoreProblem
import io.github.dernanne.hippotrophy.sync.SyncFiles
import io.github.dernanne.hippotrophy.sync.SyncLabel
import io.github.dernanne.hippotrophy.sync.SyncReadException
import io.github.dernanne.hippotrophy.sync.SyncRun
import io.github.dernanne.hippotrophy.sync.SyncServer
import io.github.dernanne.hippotrophy.sync.inWords
import io.github.dernanne.hippotrophy.sync.workoutLabel
import java.io.IOException
import kotlin.math.ceil

/** Carries a [ServerProblem] to where it is told. */
class ServerException(val problem: ServerProblem, cause: Throwable? = null) : Exception(problem.toString(), cause)

/** What went wrong with the server, in the words the settings show. */
sealed interface ServerProblem {
    data class Address(val problem: ServerAddress.Problem) : ServerProblem

    /** No network, or the server did not answer. */
    data object Unreachable : ServerProblem

    /** The same, where Android may be what keeps the app from the server: from version 17 on it has to be allowed into the local network. */
    data object LocalNetwork : ServerProblem

    /** The server's certificate is not one this phone trusts. */
    data object Certificate : ServerProblem

    /** Somebody answered, and it is no HippoTrophy server. */
    data object NotAServer : ServerProblem

    /** It speaks a newer language than this app, or another device wrote a newer format. */
    data object AppTooOld : ServerProblem
    data object WrongLogin : ServerProblem

    /** Too many wrong passwords: again in so many seconds. */
    data class TooManyAttempts(val seconds: Double) : ServerProblem

    /** It does not know this device any more: the password was changed, or the phone was set up from another one. */
    data object SignedOut : ServerProblem

    /** More than the server takes. */
    data object TooLarge : ServerProblem

    /** What came from the server is not what it should be. */
    data object Unreadable : ServerProblem

    /** One entry is in two workouts or templates of what the server has. */
    data class EntryTwice(val holders: List<SyncLabel>) : ServerProblem

    /** It has too much to do, or other devices keep writing. */
    data object Busy : ServerProblem

    /** What this phone remembers of the server is damaged, or an older version of the app left it. */
    data object Forgotten : ServerProblem

    /** The key store gives nothing out, or takes nothing. */
    data object KeyStore : ServerProblem

    /** The files of the sync could not be written or read. */
    data object Storage : ServerProblem

    /** A photo is on none of the two. */
    data object PhotoGone : ServerProblem

    /** Nothing is taken back while a workout runs … */
    data object WorkoutRuns : ServerProblem

    /** … or under a page that writes back what it was opened with. */
    data object PageIsOpen : ServerProblem
    data class Refused(val status: Int, val reason: String?) : ServerProblem
    data class Other(val message: String) : ServerProblem

    val text: String
        get() = when (this) {
            is Address -> when (problem) {
                ServerAddress.Problem.Empty -> "Enter the address of your server."
                ServerAddress.Problem.NotHTTPS -> "The address has to start with https://. Over plain http, your password would cross the network unprotected."
                ServerAddress.Problem.Invalid -> "This is not an address the app can use. It looks like https://hippotrophy.example.com."
            }
            Unreachable -> "The server could not be reached. The app tries again the next time it opens."
            LocalNetwork ->
                "The server could not be reached, and HippoTrophy is not allowed into your local network. If your server is there, allow it: " +
                    "in Android's settings under Apps → HippoTrophy → Permissions, it is called Nearby devices."
            Certificate ->
                "The server's certificate is not trusted by this phone, or it is for another address. If you made it yourself, install your certificate " +
                    "authority in Android's settings: search them for “CA certificate”."
            NotAServer -> "There is no HippoTrophy server at this address. It is the address HippoTrophy Web opens under, with nothing after it."
            AppTooOld -> "The server is ahead of this version of the app. Update HippoTrophy to go on syncing. What you do until then stays on this phone and is sent after."
            WrongLogin -> "The server did not accept the user name or password."
            is TooManyAttempts -> "Too many wrong passwords. The server takes the next one in ${wait(seconds)}."
            SignedOut -> "The server does not know this phone any more. Sign in again to go on syncing. Nothing is lost."
            TooLarge -> "The server does not take this much data. Whoever runs it can raise the limit."
            Unreadable -> "What the server sent could not be read. Nothing on this phone was changed."
            is EntryTwice ->
                "On the server, the same entry is in ${holders.map { said(it) }.inWords().ifEmpty { "more than one workout" }}, and this phone can keep it only once. " +
                    "Nothing here was changed. On another device, remove the exercise from one of them, add it again and sync."
            Busy -> "The server has a lot to do right now. The app tries again the next time it opens."
            Forgotten ->
                "What this phone remembers of the server could not be read. Disconnect and connect again. You are then asked whose data stand, so export a backup first."
            KeyStore -> "The key store of this phone did not answer. The app tries again the next time it opens."
            Storage -> "This phone could not store what the sync needs. It may be full. The app tries again the next time it opens."
            PhotoGone -> "A photo is neither on this phone nor on the server any more. Choose it again for its exercise or machine to go on syncing."
            WorkoutRuns -> "Finish your workout first."
            PageIsOpen -> "The page you have open saves when you leave it. Go back from it first."
            is Refused -> "The server answered with error $status${inBrackets(reason)}. The app tries again the next time it opens."
            is Other -> message
        }

    /** The same where the user is signing in: nothing is tried again by itself then. */
    val whileSigningIn: String
        get() = when (this) {
            Unreachable -> "The server could not be reached. Check the address, and whether this phone is in a network that leads there."
            Busy -> "The server has a lot to do right now. Try again in a moment."
            KeyStore -> "The key store of this phone did not answer. Try again in a moment."
            Storage -> "This phone could not store what the sync needs. It may be full."
            is Refused -> "The server answered with error $status${inBrackets(reason)}."
            else -> text
        }

    /** The same where the user takes back what came. The server is asked only for a photo. */
    val whileUndoing: String
        get() = when (this) {
            Unreachable, LocalNetwork, Certificate -> "It could not be taken back: a photo of it is only on the server, which could not be reached. Nothing was changed."
            PhotoGone -> "It could not be taken back: a photo of it is neither on this phone nor on the server any more. Nothing was changed."
            else -> "It could not be taken back. $text"
        }

    companion object {
        /** The client says itself what is wrong with the line; any other [IOException] is of this phone's files. */
        fun of(error: Throwable): ServerProblem = when (error) {
            is ServerException -> error.problem
            is Gzip.Problem, is SyncReadException.Unreadable, is SyncRun.Problem.WrongPhoto, is SyncRun.Problem.UnaskedAnswer,
            is DocumentMerge.Problem, is StoreProblem.UnnamedEntry -> Unreadable
            is SyncReadException.TooNew -> AppTooOld
            is SyncRun.Problem.EntryTwice -> EntryTwice(error.holders)
            is SyncFiles.Unreadable -> Forgotten
            is Secret.Unavailable -> KeyStore
            is SyncRun.Problem.PhotosMissing, is SyncServer.Refusal.NoSuchPhoto, is StoreProblem.PhotoGone -> PhotoGone
            is SyncServer.Refusal.Busy -> Busy
            is IOException -> Storage
            else -> Other("Something went wrong in the app: ${error.message ?: error::class.simpleName}")
        }

        private fun said(label: SyncLabel) = label.date?.let { workoutLabel(label.name, it) } ?: "the template ${label.name}"
        private fun inBrackets(reason: String?) = reason?.let { " ($it)" }.orEmpty()
        private fun wait(seconds: Double) = ceil(seconds / 60).toInt().coerceAtLeast(1).let { if (it == 1) "a minute" else "$it minutes" }
    }
}
