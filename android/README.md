# HippoTrophy for Android

The native Android version, in Kotlin with Jetpack Compose and Room. It is
being built step by step. So far it has the data model, the exercise catalog,
the import of iPhone backups, and read-only lists of workouts and exercises.
Logging a workout comes next.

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
| `data`    | The database, and `Library`, which applies changes to it      |
| `ui`      | The screens                                                   |

`Catalog.json` and the pictograms are not copied into this folder: the build
takes them from the iOS app, so both apps have the same catalog.

`CoverageBackupTest` imports the iOS app's coverage backup and compares the
export with the one the iOS app writes (`export/coverage-backup.json`). When
the backup format changes, both apps have to change.

## Different from the iPhone app

- Reads backup format 31 only. Older files have to be exported again from a
  current iPhone app.
- An import adds to what is there; it cannot replace the workouts.
- Merging an exercise into another uses the suggested fields, without a way to
  change them.
- Templates are imported but not shown yet, and the export has no button yet.
- Weights are shown in kg.
- No health data and no watch. Heart rate and calories in a backup are kept,
  shown and exported again.
