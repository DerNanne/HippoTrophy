package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.selectAll
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.model.DurationText
import io.github.dernanne.hippotrophy.model.EffortScale
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.FieldType
import io.github.dernanne.hippotrophy.model.LoggedSet
import io.github.dernanne.hippotrophy.model.LoggedValue
import io.github.dernanne.hippotrophy.model.SetSide
import io.github.dernanne.hippotrophy.model.WeightUnit
import io.github.dernanne.hippotrophy.model.canonicalText
import io.github.dernanne.hippotrophy.training.SetClock
import io.github.dernanne.hippotrophy.training.accepted
import io.github.dernanne.hippotrophy.training.editText
import io.github.dernanne.hippotrophy.training.settled
import io.github.dernanne.hippotrophy.training.startsWith
import io.github.dernanne.hippotrophy.training.typed

/** A set's field the cursor is to go to. */
data class FieldTarget(val setId: String, val key: String)

/** The fields the keyboard can type into; a duration has a dialog. */
val LoggedSet.typedFields: List<LoggedValue> get() = values.filter { it.type != FieldType.Time.raw }

class SetActions(
    val change: ((LoggedSet) -> LoggedSet) -> Unit,
    val tick: () -> Unit,
    val copy: () -> Unit,
    val delete: () -> Unit,
    /** Next on the keyboard, from the field with this key. */
    val next: (String) -> Unit,
    /** Starts its clock; null where there is none to start. */
    val start: (() -> Unit)? = null,
)

/** One set to log. [label] says which one it is; [hasControls] is false for an exercise logged once, [hasTick] in a template. */
@Composable
fun SetRow(entry: Entry, set: LoggedSet, label: String, hasControls: Boolean, hasTick: Boolean, isHalfDone: Boolean, target: FieldTarget?, onTargeted: () -> Unit, actions: SetActions, clock: SetClock? = null) {
    val unit = LocalWeightUnit.current
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.Top) {
        Text(label, Modifier.width(32.dp).padding(top = 12.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
        FlowRow(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            set.values.forEach { value ->
                fun put(new: LoggedValue) = actions.change { it.copy(values = it.values.map { old -> if (old.key == new.key) new else old }) }
                if (value.type == FieldType.Time.raw) {
                    DurationCell(value, ::put)
                } else {
                    ValueCell(
                        value, target?.setId == set.id && target.key == value.key, onTargeted,
                        // Read when typed, as another field may have changed since.
                        onType = { text -> actions.change { it.copy(values = it.values.map { old -> if (old.key == value.key) old.typed(text, unit) else old }) } },
                        onNext = { actions.next(value.key) },
                    )
                }
            }
        }
        if (actions.start != null) IconButton(actions.start, Modifier.width(40.dp)) {
            Icon(painterResource(R.drawable.ic_play), "Start Set $label", tint = MaterialTheme.colorScheme.tertiary)
        }
        if (entry.effortScale != EffortScale.Off) EffortButton(entry.effortScale, set.effort) { effort -> actions.change { it.copy(effort = effort) } }
        if (hasTick) IconButton(actions.tick) {
            val (icon, text) = when {
                set.done -> R.drawable.ic_done to "Done"
                isHalfDone -> (if (entry.startsWith == SetSide.Right) R.drawable.ic_half_right else R.drawable.ic_half_left) to "One Side Done"
                else -> R.drawable.ic_open to "Not Done"
            }
            Icon(painterResource(icon), "$text, Set $label", tint = if (set.done || isHalfDone) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline)
        }
        if (hasControls) SetMenu(label, actions)
    }
    if (clock != null) InlineClock(clock)
}

@Composable
private fun SetMenu(label: String, actions: SetActions) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        IconButton({ isOpen = true }, Modifier.width(28.dp)) {
            Icon(painterResource(R.drawable.ic_more), "More for Set $label", tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        DropdownMenu(isOpen, { isOpen = false }) {
            DropdownMenuItem({ Text("Copy Set") }, { isOpen = false; actions.copy() })
            DropdownMenuItem({ Text("Delete Set") }, { isOpen = false; actions.delete() })
        }
    }
}

private fun LoggedValue.placeholder(unit: WeightUnit): String = when (FieldType.of(type)) {
    FieldType.Weight, FieldType.Assistance -> unit.symbol
    FieldType.Reps -> "reps"
    FieldType.Text -> "text"
    FieldType.HeartRate -> "bpm"
    else -> "0"
}

@Composable
private fun CellFrame(label: String, isFocused: Boolean, isWide: Boolean, onClick: (() -> Unit)? = null, content: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.width(if (isWide) 130.dp else 62.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(
            Modifier.fillMaxWidth().heightIn(min = 46.dp)
                .border(if (isFocused) 2.dp else 1.dp, if (isFocused) colors.primary else colors.outlineVariant, MaterialTheme.shapes.small)
                .then(if (onClick != null) Modifier.clickable(onClickLabel = label, onClick = onClick) else Modifier),
            contentAlignment = Alignment.Center,
        ) { content() }
        Text(label, style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** A value to type. It holds the text as typed and hands on what it says. */
@Composable
private fun ValueCell(value: LoggedValue, isTarget: Boolean, onTargeted: () -> Unit, onType: (String) -> Unit, onNext: () -> Unit) {
    val type = FieldType.of(value.type) ?: FieldType.Number
    val unit = LocalWeightUnit.current
    val state = rememberTextFieldState(value.editText(unit))
    // What the app wrote into the field, which is nothing typed: a weight shown rounded stays as it is stored.
    var written by remember { mutableStateOf(state.text.toString()) }
    fun write(text: String) {
        written = text
        state.setTextAndPlaceCursorAtEnd(text)
    }
    val currentOnType by rememberUpdatedState(onType)
    val interactions = remember { MutableInteractionSource() }
    val isFocused by interactions.collectIsFocusedAsState()
    val focus = remember { FocusRequester() }
    LaunchedEffect(state) {
        snapshotFlow { state.text.toString() }.collect { text ->
            if (text == written) return@collect
            written = text
            currentOnType(text)
        }
    }
    // In step with a value changed elsewhere, without disturbing what is typed.
    LaunchedEffect(value.number, value.text, value.type, unit) {
        val shown = value.typed(state.text.toString(), unit)
        if (state.text.toString() == written && (shown.number != value.number || shown.text != value.text)) write(value.editText(unit))
    }
    LaunchedEffect(isTarget) {
        if (isTarget) {
            focus.requestFocus()
            onTargeted()
        }
    }
    LaunchedEffect(isFocused) {
        if (isFocused) {
            // Whole, so that typing replaces the last time's number.
            state.edit { selectAll() }
        } else {
            val settled = type.settled(state.text.toString())
            if (settled != state.text.toString()) write(settled)
        }
    }
    val style = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface, textAlign = TextAlign.Center)
    CellFrame(value.label, isFocused, isWide = type == FieldType.Text) {
        BasicTextField(
            state, Modifier.fillMaxWidth().padding(4.dp, 12.dp).focusRequester(focus).semantics { contentDescription = value.label },
            inputTransformation = {
                val typed = asCharSequence().toString()
                if (type.accepted(typed, originalText.toString()) != typed) revertAllChanges()
            },
            textStyle = style, lineLimits = TextFieldLineLimits.SingleLine, interactionSource = interactions,
            cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
            keyboardOptions = KeyboardOptions(
                keyboardType = when (type) {
                    FieldType.Text -> KeyboardType.Text
                    FieldType.Reps, FieldType.HeartRate -> KeyboardType.Number
                    else -> KeyboardType.Decimal
                },
                imeAction = ImeAction.Next,
            ),
            onKeyboardAction = { onNext() },
            decorator = { field ->
                if (state.text.isEmpty()) Text(value.placeholder(unit), Modifier.fillMaxWidth(), style = style, color = MaterialTheme.colorScheme.outline)
                field()
            },
        )
    }
}

@Composable
private fun DurationCell(value: LoggedValue, onChange: (LoggedValue) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    CellFrame(value.label, isFocused = false, isWide = false, onClick = { isOpen = true }) {
        Text(
            if (value.isEmpty) "0:00" else DurationText.of(value.number?.toInt() ?: 0), maxLines = 1,
            color = if (value.isEmpty) MaterialTheme.colorScheme.outline else MaterialTheme.colorScheme.onSurface,
        )
    }
    if (isOpen) {
        DurationDialog(value.label.ifBlank { "Duration" }, value.number?.toInt(), onClose = { isOpen = false }) { seconds ->
            onChange(value.copy(number = seconds?.toDouble()))
        }
    }
}

/** "830" is 8:30, as on a kitchen timer. With a [limit] there has to be a time, and none longer. */
@Composable
fun DurationDialog(title: String, seconds: Int?, onClose: () -> Unit, limit: Int? = null, onPick: (Int?) -> Unit) {
    val before = seconds?.let(DurationText::of).orEmpty()
    var text by remember { mutableStateOf(TextFieldValue(before, TextRange(0, before.length))) }
    val typed = DurationText.seconds(text.text)
    val isValid = if (limit == null) text.text.isBlank() || typed != null else typed != null && typed <= limit
    val focus = remember { FocusRequester() }
    fun pick() {
        if (!isValid) return
        // Closed first: what is picked may be what it is open for.
        onClose()
        onPick(typed)
    }
    AlertDialog(
        onDismissRequest = onClose,
        title = { Text(title) },
        text = {
            OutlinedTextField(
                text, { text = it }, Modifier.focusRequester(focus), singleLine = true, isError = !isValid, placeholder = { Text("0:00") },
                supportingText = {
                    Text(if (limit != null) "No more than ${DurationText.of(limit)}, the time on the clock." else typed?.let { "= ${DurationText.of(it)}" } ?: "Type 830 for 8:30")
                },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { pick() }),
            )
            LaunchedEffect(Unit) { focus.requestFocus() }
        },
        confirmButton = { TextButton(::pick, enabled = isValid) { Text("Done") } },
        dismissButton = { TextButton(onClose) { Text("Cancel") } },
    )
}

fun effortText(effort: Double?, scale: EffortScale): String = when {
    effort == null || scale == EffortScale.Off -> ""
    scale == EffortScale.Rir -> "RIR ${canonicalText(effort)}"
    else -> levels.getOrElse(effort.toInt()) { "" }
}

private val levels = listOf("Easy", "Normal", "Hard")

/** Each step of reps in reserve a tap logs, and what it means. */
private val rirSteps = listOf(
    0.0 to "Nothing left", 0.5 to "Half a rep, at most", 1.0 to "One more rep", 2.0 to "Two more reps", 3.0 to "Three more reps", 4.0 to "Four or more",
)

private fun effortColor(effort: Double, scale: EffortScale): Color {
    val hard = if (scale == EffortScale.Rir) effort < 1 else effort == 2.0
    val easy = if (scale == EffortScale.Rir) effort >= 3 else effort == 0.0
    return if (hard) Color(0xFFD9483B) else if (easy) Color(0xFF3F9B57) else Color(0xFFC98312)
}

@Composable
private fun EffortButton(scale: EffortScale, effort: Double?, onChange: (Double?) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        Box(
            Modifier.width(60.dp).height(46.dp).clickable(onClickLabel = "Rate Effort") { isOpen = true }, contentAlignment = Alignment.Center,
        ) {
            Text(
                effortText(effort, scale).ifEmpty { "Rate" }, style = MaterialTheme.typography.labelLarge, maxLines = 1,
                color = effort?.let { effortColor(it, scale) } ?: MaterialTheme.colorScheme.outline,
            )
        }
        DropdownMenu(isOpen, { isOpen = false }) {
            fun pick(value: Double?) {
                isOpen = false
                onChange(value)
            }
            if (scale == EffortScale.Rir) {
                rirSteps.forEach { (step, meaning) ->
                    val number = if (step == 4.0) "4+" else canonicalText(step)
                    DropdownMenuItem({ Text("$number  ·  $meaning") }, { pick(step) })
                }
                Row(Modifier.padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    TextButton({ onChange(((effort ?: 0.0) - 0.5).coerceAtLeast(0.0)) }) { Text("−½") }
                    Text(effortText(effort, scale).ifEmpty { "RIR –" })
                    TextButton({ onChange(((effort ?: 0.0) + 0.5).coerceAtMost(10.0)) }) { Text("+½") }
                }
            } else {
                levels.forEachIndexed { index, level ->
                    DropdownMenuItem({ Text(level, color = effortColor(index.toDouble(), scale)) }, { pick(index.toDouble()) })
                }
            }
            if (effort != null) DropdownMenuItem({ Text("Clear") }, { pick(null) })
        }
    }
}
