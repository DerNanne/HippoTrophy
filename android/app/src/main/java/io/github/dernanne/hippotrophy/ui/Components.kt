package io.github.dernanne.hippotrophy.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import io.github.dernanne.hippotrophy.R
import io.github.dernanne.hippotrophy.data.Library
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.WeightUnit

/** The unit weights are shown and typed in, as set in the settings. */
val LocalWeightUnit = staticCompositionLocalOf { WeightUnit.Kilograms }

@Composable
fun BackButton(onClick: () -> Unit) {
    IconButton(onClick) { Icon(painterResource(R.drawable.ic_back), contentDescription = "Back") }
}

@Composable
fun EmptyNote(title: String, text: String, modifier: Modifier = Modifier) {
    // Scrolls, so that it can be pulled down like a list.
    Box(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(32.dp), contentAlignment = Alignment.Center) {
        Text("$title\n\n$text", textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** One of several answers. */
@Composable
fun Choice(text: String, selected: Boolean, modifier: Modifier = Modifier, detail: String? = null, onSelect: () -> Unit) {
    Row(
        modifier.fillMaxWidth().selectable(selected, role = Role.RadioButton, onClick = onSelect).padding(vertical = 4.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        RadioButton(selected, onClick = null)
        Column {
            Text(text)
            if (detail != null) Detail(detail)
        }
    }
}

/** One of several things that can each be ticked. */
@Composable
fun CheckRow(text: String, isOn: Boolean, onToggle: () -> Unit) = Row(
    Modifier.fillMaxWidth().toggleable(isOn, role = Role.Checkbox) { onToggle() }.padding(vertical = 12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
) {
    Checkbox(isOn, onCheckedChange = null)
    Text(text)
}

/** What is said beside the thing itself. */
@Composable
fun Detail(text: String, modifier: Modifier = Modifier, color: Color = MaterialTheme.colorScheme.onSurfaceVariant) = Text(text, modifier, color = color, style = MaterialTheme.typography.bodyMedium)

/** The title of a part of a page. */
@Composable
fun Heading(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.padding(top = 12.dp).semantics { heading() }, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)

/** The catalog's pictogram, the user's photo, or a dumbbell. */
@Composable
fun ExercisePicture(library: Library, exercise: Exercise, modifier: Modifier = Modifier) {
    val photo by shownPhoto(library, exercise.id.takeIf { exercise.catalogKey == null })
    // Light in dark mode too: the pictograms are drawn for it.
    Box(modifier.size(72.dp, 48.dp).clip(RoundedCornerShape(6.dp)).background(Color(0xFFF5F5F5)), Alignment.Center) {
        val picture = photo
        when {
            exercise.catalogKey != null -> AsyncImage(
                "file:///android_asset/pictograms/${exercise.catalogKey}.svg", contentDescription = null, Modifier.fillMaxSize(),
            )
            picture != null -> FramedPhoto(picture.image, picture.framing, Modifier.fillMaxSize())
            else -> Icon(painterResource(R.drawable.ic_dumbbell), contentDescription = null, tint = Color.Gray)
        }
    }
}
