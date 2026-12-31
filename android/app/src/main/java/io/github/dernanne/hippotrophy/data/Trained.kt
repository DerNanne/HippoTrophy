package io.github.dernanne.hippotrophy.data

import io.github.dernanne.hippotrophy.model.Exercise
import io.github.dernanne.hippotrophy.model.WorkoutWithEntries
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.stateIn

/**
 * Every workout, the latest first and without templates, and the exercises as
 * they are filed today. Not a data class: comparing two of them would be work
 * for the main thread, and a new one is only made when something is different.
 */
class Trained(val workouts: List<WorkoutWithEntries>, val exercises: List<Exercise>) {
    companion object {
        /**
         * Read once for all screens, away from the main thread, and kept from one
         * to the next: a thousand workouts take a moment. Null until the first
         * screen that asks has them.
         */
        fun watch(dao: LibraryDao): StateFlow<Trained?> =
            combine(dao.watchWorkouts().distinctUntilChanged(), dao.watchExercises().distinctUntilChanged(), ::Trained)
                .stateIn(CoroutineScope(SupervisorJob() + Dispatchers.Default), SharingStarted.WhileSubscribed(5_000), null)
    }
}
