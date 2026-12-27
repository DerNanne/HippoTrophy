# HippoTrophy for Android

The native Android version, in Kotlin with Jetpack Compose and Room. It is
being built step by step. So far it logs workouts with ratings, supersets, a
rest timer and what was done the last time, keeps templates and planned
workouts, shows an exercise's history with its records, and imports and
exports the iPhone app's backups. The graphs and the sync come later.

## Build

Needs JDK 21 and the Android SDK (platform 37.2, build-tools 37.0.0), found
through `ANDROID_HOME` or `local.properties`. Runs on Android 10 (API 29) and
later.

```sh
cd android
./gradlew installDebug                 # onto the connected phone or emulator
./gradlew testDebugUnitTest lintDebug  # tests on the computer
./gradlew connectedDebugAndroidTest    # tests on the device
```

## How it is laid out

Everything is under `app/src/main/java/io/github/dernanne/hippotrophy/`:

| Folder    | Holds                                                         |
| --------- | ------------------------------------------------------------- |
| `model`   | Room entities and the values of a set                         |
| `backup`  | Reading, planning, importing and exporting backup files       |
| `catalog` | The catalog and how it is matched with the exercises on file  |
| `data`    | The database, `Library`, which applies changes to it, settings |
| `training`| The rules of logging, and `Training`, the workout running     |
| `rest`    | The rest on the lock screen and the alarm at its end          |
| `ui`      | The screens                                                   |

`Catalog.json` and the pictograms are not copied into this folder: the build
takes them from the iOS app, so both apps have the same catalog.

The rules in `training` are pure functions on `WorkoutWithEntries`, except for
`Training`: it holds the one workout being trained, stores it with every
change, and takes it up again after the app was killed. A rest needs no
running app either: the system counts the notification down, and an exact
alarm announces the end.

Templates and planned workouts are workouts with `isTemplate`. `TemplateShelf`
says in which order they stand and what each move changes, and when a planned
workout has had its time (`export/planned-expiry.json`).

`CoverageBackupTest` imports the iOS app's coverage backup and compares the
export with the one the iOS app writes (`export/coverage-backup.json`);
`RecordsTest` does the same for the records (`export/coverage-expected.json`). When
the backup format changes, both apps have to change.

## Different from the iPhone app

- Reads backup format 31 only. Older files have to be exported again from a
  current iPhone app.
- An import adds to what is there; it cannot replace the workouts.
- Merging an exercise into another uses the suggested fields, without a way to
  change them.
- Templates are moved with their menu, not dragged.
- An exercise's history has no graph yet, and does not work out what one side
  lifted of a weight shared by both.
- No backup is made or read while a workout is being trained.
- Weights are shown in kg.
- Left and right are always one list, sets cannot be dragged into another
  order, and every workout has ticks.
- No Start button that times a set of cardio; its duration is typed.
- A finished workout can be edited but not resumed, and one left running does
  not end by itself.
- A new exercise of one's own starts with weight and reps; there is no editor
  for exercises yet.
- No health data and no watch. Heart rate and calories in a backup are kept,
  shown and exported again.
