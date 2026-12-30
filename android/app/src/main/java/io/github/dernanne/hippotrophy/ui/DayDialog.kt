package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.server.HoldsSync
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset

// The picker counts in days of UTC.
private val LocalDate.millis: Long get() = atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
private val Long.day: LocalDate get() = Instant.ofEpochMilli(this).atZone(ZoneOffset.UTC).toLocalDate()

/** A day to pick, from [earliest] on. [day] itself can always be kept. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DayDialog(day: LocalDate, onClose: () -> Unit, onPick: (LocalDate) -> Unit, earliest: LocalDate? = null, confirm: String = "Done", text: String? = null) {
    HoldsSync()
    val state = rememberDatePickerState(
        day.millis,
        selectableDates = object : SelectableDates {
            override fun isSelectableDate(utcTimeMillis: Long) = earliest == null || utcTimeMillis.day.let { it == day || it >= earliest }
            override fun isSelectableYear(year: Int) = earliest == null || year >= minOf(day, earliest).year
        },
    )
    DatePickerDialog(
        onClose,
        confirmButton = {
            TextButton({
                onClose()
                state.selectedDateMillis?.let { onPick(it.day) }
            }) { Text(confirm) }
        },
        dismissButton = { TextButton(onClose) { Text("Cancel") } },
    ) {
        val scrolling = Modifier.verticalScroll(rememberScrollState())
        // The text takes the place of the day in large, or the last week would be cut off.
        if (text == null) DatePicker(state, scrolling)
        else DatePicker(state, scrolling, title = { Text(text, Modifier.padding(24.dp, 20.dp, 24.dp, 8.dp), style = MaterialTheme.typography.bodyMedium) }, headline = null, showModeToggle = false)
    }
}
