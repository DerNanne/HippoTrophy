package io.github.dernanne.hippotrophy.sync

import java.time.Instant

/** What somebody has, in a few numbers: shown for both sides where the user has to say whose data stand. */
data class SyncStand(val workouts: Int, val templates: Int, val exercises: Int, val lastWorkout: Instant?) {
    companion object {
        fun of(document: SyncDocument) = SyncStand(
            document.workouts.size, document.templates.values.count { it.deletedAt == null }, document.exercises.size,
            document.workouts.values.maxOfOrNull { it.date },
        )
    }
}

/** Deletions by name, for the user to see what they say yes or no to. */
data class DeletionList(
    /** The kinds in the order the user would miss them in. */
    val groups: List<Group>,
) {
    data class Group(val kind: SyncRecord.Kind, val labels: List<SyncLabel>)

    val count: Int get() = groups.sumOf { it.labels.size }

    /** "10 workouts", "10 workouts, 2 templates and 1 gym". */
    val summary: String get() = groups.map { it.kind.counted(it.labels.size) }.inWords()

    companion object {
        /** [document] is one that still has them. */
        fun of(records: Set<SyncRecord>, document: SyncDocument): DeletionList = DeletionList(
            records.mapNotNull { record -> document.label(record)?.let { it to record } }.sortedWith(SyncLabel.order)
                .groupBy({ it.second.kind }, { it.first }).map { (kind, labels) -> Group(kind, labels) }.sortedBy { it.kind.rank },
        )
    }
}
