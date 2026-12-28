package io.github.dernanne.hippotrophy.model

import java.text.DecimalFormatSymbols
import java.util.Locale

object DurationText {
    const val MAX_SECONDS = 24 * 3600 - 1

    /** 510 → "8:30", 5025 → "1:23:45". */
    fun of(total: Int): String {
        val (hours, minutes, seconds) = Triple(total / 3600, total % 3600 / 60, total % 60)
        return if (hours > 0) "%d:%02d:%02d".format(Locale.ROOT, hours, minutes, seconds) else "%d:%02d".format(Locale.ROOT, minutes, seconds)
    }

    /** What was typed: "8:30", or "830" read from the back in pairs; null for anything else. */
    fun seconds(text: String): Int? {
        val typed = text.trim()
        val parts = if (':' in typed) typed.split(":") else typed.reversed().chunked(2).map { it.reversed() }.reversed()
        if (typed.isEmpty()) return null
        if (parts.size > 3) return if (typed.all(Char::isDigit)) MAX_SECONDS else null
        val total = parts.fold(0L) { total, part ->
            val piece = if (part.isEmpty()) 0 else part.takeIf { it.all(Char::isDigit) }?.toLongOrNull() ?: return null
            total * 60 + piece
        }
        return minOf(total, MAX_SECONDS.toLong()).toInt()
    }
}

/** Without a needless ".0". */
fun canonicalText(number: Double): String =
    if (number == Math.rint(number) && Math.abs(number) < 1e15) number.toLong().toString() else number.toString()

/** The nearest whole number, a half away from zero, as in the iOS app. */
private fun whole(number: Double): Double = Math.copySign(Math.floor(Math.abs(number) + 0.5), number)

/** The value as another kind of one; empty where it cannot be read as that. */
fun LoggedValue.converted(to: String): LoggedValue {
    if (to == type || isEmpty) return copy(type = to)
    val number = number ?: when (to) {
        FieldType.Time.raw -> DurationText.seconds(text.orEmpty())?.toDouble()
        else -> numberIn(text.orEmpty())
    }
    return when (to) {
        FieldType.Text.raw -> copy(
            type = to, number = null,
            text = this.number?.let { if (type == FieldType.Time.raw) DurationText.of(it.toInt()) else canonicalText(it) },
        )
        FieldType.Reps.raw, FieldType.HeartRate.raw -> copy(type = to, text = null, number = number?.let(::whole))
        FieldType.Time.raw -> copy(
            type = to, text = null, number = number?.let { whole(it).coerceIn(0.0, DurationText.MAX_SECONDS.toDouble()) },
        )
        else -> copy(type = to, text = null, number = number)
    }
}

/** The number a text begins with, "80 kg" or "12,5"; null when there is another one behind it. */
private fun numberIn(text: String): Double? {
    val part = Regex("""^(\d+[.,]?\d*|[.,]\d+)""").find(text.trim())?.value ?: return null
    if (text.trim().drop(part.length).any(Char::isDigit)) return null
    return part.replace(',', '.').toDoubleOrNull()
}

/** What a set shows: "80 kg", "8", "1:30"; "—" for an empty value. */
fun LoggedValue.displayText(): String {
    if (isEmpty) return "—"
    val number = number ?: return text.orEmpty()
    fun localized(value: Double) = canonicalText(value).replace('.', DecimalFormatSymbols.getInstance().decimalSeparator)
    return when (FieldType.of(type)) {
        FieldType.Weight, FieldType.Assistance -> localized(Math.rint(number * 100) / 100) + " kg"
        FieldType.Reps -> "${number.toLong()}"
        FieldType.HeartRate -> "${number.toLong()} bpm"
        FieldType.Time -> DurationText.of(number.toInt())
        else -> localized(number)
    }
}
