package io.github.dernanne.hippotrophy.statistics

import io.github.dernanne.hippotrophy.exercises.CategoryFilter
import io.github.dernanne.hippotrophy.model.Entry
import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.ExerciseCategory
import io.github.dernanne.hippotrophy.model.ExerciseIdentity
import io.github.dernanne.hippotrophy.training.identity
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

// Which categories are counted, in the settings and in the menus. The rules are
// those of `CategoryFilter.swift` and `ActivityGraphs.swift`; `exercises.CategoryFilter`
// is one choice, and "No Category" one of them.

private val strength = CategoryFilter(ExerciseCategory.Strength)
private val cardio = CategoryFilter(ExerciseCategory.Cardio)

/** As the settings keep it, "" for No Category. */
val CategoryFilter.stored: String get() = category?.name?.lowercase().orEmpty()

/** Every name once, and those that are none left out. */
private fun categories(stored: String?): List<CategoryFilter> {
    val ids = try {
        Json.decodeFromString<List<String>>(stored.orEmpty())
    } catch (_: SerializationException) {
        emptyList()
    }
    return ids.mapNotNull { id -> CategoryFilter.all.find { it.stored == id } }.distinct()
}

private fun text(categories: Collection<CategoryFilter>): String = Json.encodeToString(categories.map { it.stored })

/** The category each entry counts under: the one its exercise has today, or No Category when the exercise is gone. */
class FiledCategories(exercises: List<Exercise>) {
    private val byIdentity: Map<ExerciseIdentity, CategoryFilter> = exercises.associate { it.identity to CategoryFilter.of(it) }

    fun of(entry: Entry): CategoryFilter = byIdentity[entry.identity] ?: CategoryFilter(null)
}

/** The categories the heat map counts. Strength alone unless more are picked, and never none. */
data class CountedCategories(val picked: Set<CategoryFilter>) {
    val stored: String get() = text(CategoryFilter.all.filter { it in picked })

    /** The last one picked stays. */
    fun toggling(category: CategoryFilter): CountedCategories = when {
        category !in picked -> CountedCategories(picked + category)
        picked.size > 1 -> CountedCategories(picked - category)
        else -> this
    }

    /** The names while there are one or two of them. */
    val title: String
        get() = when (picked.size) {
            CategoryFilter.all.size -> "All Categories"
            1, 2 -> CategoryFilter.all.filter { it in picked }.joinToString { it.title }
            else -> "${picked.size} Categories"
        }

    companion object {
        val standard = CountedCategories(setOf(strength))

        fun of(stored: String?): CountedCategories = categories(stored).toSet().ifEmpty { null }?.let(::CountedCategories) ?: standard
    }
}

/** The activity graphs, a category each and none twice, in the order they are turned through. There is always one. */
data class ActivityGraphs(val categories: List<CategoryFilter>) {
    val stored: String get() = text(categories)

    val isStandard: Boolean get() = this == standard

    val unshown: List<CategoryFilter> get() = CategoryFilter.all - categories.toSet()

    /** What the graph at [index] can show: what it does, and every category without a graph. */
    fun choices(index: Int): List<CategoryFilter> = CategoryFilter.all.filter { it == categories[index] || it !in categories }

    fun adding(category: CategoryFilter, after: Int): ActivityGraphs =
        if (category in categories) this else ActivityGraphs(categories.toMutableList().apply { add(minOf(after + 1, size), category) })

    fun replacing(index: Int, with: CategoryFilter): ActivityGraphs =
        if (with in categories) this else ActivityGraphs(categories.mapIndexed { at, category -> if (at == index) with else category })

    fun removing(index: Int): ActivityGraphs = if (categories.size == 1) this else ActivityGraphs(categories.filterIndexed { at, _ -> at != index })

    /** Swaps it with the neighbour [by] places away; past either end it stays. */
    fun moving(index: Int, by: Int): ActivityGraphs {
        val to = index + by
        if (index !in categories.indices || to !in categories.indices) return this
        return ActivityGraphs(categories.toMutableList().apply { add(to, removeAt(index)) })
    }

    companion object {
        val standard = ActivityGraphs(listOf(strength, cardio))

        fun of(stored: String?): ActivityGraphs = categories(stored).ifEmpty { null }?.let(::ActivityGraphs) ?: standard
    }
}
