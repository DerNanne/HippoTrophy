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
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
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
import io.github.dernanne.hippotrophy.model.Photo

@Composable
fun BackButton(onClick: () -> Unit) {
    IconButton(onClick) { Icon(painterResource(R.drawable.ic_back), contentDescription = "Back") }
}

@Composable
fun EmptyNote(title: String, text: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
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
    val photo by produceState<Photo?>(null, exercise.id, exercise.catalogKey) {
        value = if (exercise.catalogKey == null) library.dao.photo(exercise.id) else null
    }
    // Light in dark mode too: the pictograms are drawn for it.
    Box(modifier.size(72.dp, 48.dp).clip(RoundedCornerShape(6.dp)).background(Color(0xFFF5F5F5)), Alignment.Center) {
        val picture = photo
        when {
            exercise.catalogKey != null -> AsyncImage(
                "file:///android_asset/pictograms/${exercise.catalogKey}.svg", contentDescription = null, Modifier.fillMaxSize(),
            )
            picture != null -> AsyncImage(
                picture.data, contentDescription = null,
                Modifier.fillMaxSize().clipToBounds().graphicsLayer {
                    scaleX = picture.zoom.toFloat()
                    scaleY = picture.zoom.toFloat()
                },
                contentScale = ContentScale.Crop,
                alignment = BiasAlignment((picture.x * 2 - 1).toFloat(), (picture.y * 2 - 1).toFloat()),
            )
            else -> Icon(painterResource(R.drawable.ic_dumbbell), contentDescription = null, tint = Color.Gray)
        }
    }
}
