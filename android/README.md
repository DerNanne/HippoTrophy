# HippoTrophy for Android

The native Android version, in Kotlin with Jetpack Compose and Room. It is
being built step by step. So far it logs workouts with ratings, supersets, a
rest timer, a clock for cardio and isometrics and what was done the last time,
in kilograms or pounds, keeps templates and planned workouts, has the user's
own exercises beside the catalog's, gyms with their machines, and photos of
machines and own exercises, shows an exercise's history with its records and
its progress, when and which muscles were trained, imports and exports the
iPhone app's backups, and syncs with a HippoTrophy server.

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

GitHub runs the tests on the computer with every push that touches something
they depend on (`.github/workflows/android.yml`), those on the device it does
not. Files the tests read from outside this folder are named in that workflow
and in `app/build.gradle.kts`; one that is missing there can change without a
test noticing.

## How it is laid out

Everything is under `app/src/main/java/io/github/dernanne/hippotrophy/`:

| Folder    | Holds                                                         |
| --------- | ------------------------------------------------------------- |
| `model`   | Room entities, the values of a set and the unit of weights    |
| `backup`  | Reading, planning, importing and exporting backup files       |
| `exercises` | Editing, merging and reviewing exercises, and where their values go when they change |
| `catalog` | The catalog and how it is matched with the exercises on file  |
| `data`    | The database, `Library`, which applies changes to it, settings |
| `gyms`    | Names, order and what a deletion does, for gyms and machines  |
| `photos`  | The part of a photo that is shown, and what an edit does to it |
| `training`| The rules of logging, and `Training`, the workout running     |
| `rest`    | The rest and the clock on the lock screen, their alarms, and what is asked there |
| `statistics` | What the graphs show: progress, activity, sets per muscle, and their axes |
| `sync`    | The store as a document, back into the store, merging, and `SyncRun`, one run against a server |
| `server`  | The server itself: its address, signing in, the requests, and when it is synced with |
| `ui`      | The screens                                                   |

`Catalog.json` and the pictograms are not copied into this folder: the build
takes them from the iOS app, so both apps have the same catalog. The figures of
the heat map come from `export/outlines.json` the same way.

The rules in `training` are pure functions on `WorkoutWithEntries`, except for
`Training`: it holds the one workout being trained, stores it with every
change, and takes it up again after the app was killed. A rest needs no
running app either: the system counts the notification down, and an exact
alarm announces the end.

The same goes for the clock of a set. `SetClock` counts from a moment and is
kept with the running workout in `Training`'s own record, not in the database:
neither a backup nor the sync has a place for a set that is still going on.
Once it is over the set has a `Timing`, and `TimedSets` says what becomes of
its fields. `SetClockTest` runs every case of `export/coverage-timed-sets.json`.
`Running` says when to ask whether a set or a workout still goes on, and how
one ends that was forgotten; `Training` carries it out, at the next start if
the app was gone by then. What a workout changed of the editor's settings
(`EditorOverrides`) and whether it can be taken up again are in the record too.

Weights are stored in kilograms. `WeightUnit` is the only place that converts,
rounds and writes them, with the rules of `WeightUnit.swift`; a screen takes
the unit from `LocalWeightUnit`. A field shows a weight rounded, and what is
stored changes only when something else is typed.

What is dragged goes through `rememberDragOrder`: the new order is shown while
the finger is down and stored once it lets go. Every row that can be dragged
has accessibility actions that move it by one place.

Templates and planned workouts are workouts with `isTemplate`. `TemplateShelf`
says in which order they stand and what each move changes, and when a planned
workout has had its time (`export/planned-expiry.json`).

`CoverageBackupTest` imports the iOS app's coverage backup and compares the
export with the one the iOS app writes (`export/coverage-backup.json`);
`RecordsTest` does the same for the records (`export/coverage-expected.json`). When
the backup format changes, both apps have to change.

`exercises` holds the rules all three apps share: a field is its title and its
kind, never its key; an exercise of a file is the catalog's only when every
field fits, and where one only may fit, the import asks. `FieldFitTest` and
`SharedImportsTest` run the cases of `export/` that the iOS app writes
(`field-fits.json`, `coverage-document-imports.json`,
`coverage-extra-values.json`), so the questions, their words and what comes of
each answer are the same everywhere. `MergeExercisesTest` does the same for
exercises merged by hand (`coverage-document-merges.json`).

What an edited exercise does to the workouts is worked out twice from one
`EntryFit`: `FieldChangeImpact` says it in the editor, and `LoggedChanges` does
it. `EditExerciseTest` checks with random edits that as much is gone afterwards
as was said before. A change that reaches into every workout goes through
`Training.reaching`, so that the running one follows too.

A gym or machine is found by its name the way an exercise is, with
`exerciseKey`. `GymChoices` says which names are free, how the lists stand and
what the question before a deletion says; `LibraryGyms` does it.

A photo is stored as the iPhone app stores it, so that a backup carries it both
ways unchanged: a JPEG of at most 1600 pixels on the long side, upright and
without what the camera wrote into it (`PhotoFile`), with the middle of the part
shown and its zoom beside it (`PhotoFraming`). One that arrives in a backup in
that form is kept byte for byte. A photo has no foreign key: whoever deletes its
exercise or machine deletes it too. The app asks for no permission for photos.
Android's photo picker and file picker hand over the one that was picked, and
the camera app takes one into a file in the cache that `FileProvider` lends it.

## The statistics

`statistics` counts, in pure types that know neither the database nor Compose;
the screens draw with Compose's own canvas, without a library for charts.
`ExpectedStatisticsTest` compares with every part of
`export/coverage-expected.json`, in the time zone and with the first weekday
the file names, and turns red when the file has a part it does not read.

- `Trained` is every workout with the exercises as they are filed today. It is
  read once for all screens and away from the main thread, because reading is
  what takes time, not counting. A screen takes it from `services.trained` and
  counts in `calculated { … }`, which stays off the main thread too.
- Everything is counted in kilograms. `ProgressMetric` turns it into the unit
  shown with `WeightUnit`, and the axis is laid out in that unit.
- A graph is one element for TalkBack: it reads its title and the workout or
  day it stands at, and is moved like a slider (`steppedThrough`).

To see how the app copes with a lot, fill it with a thousand made-up workouts.
They are added to what is there, so use an emulator:

```sh
./gradlew installDebug installDebugAndroidTest
adb shell am instrument -w -e fillApp 1 \
  -e class io.github.dernanne.hippotrophy.StatisticsScreenTest#fillTheApp \
  io.github.dernanne.hippotrophy.test/androidx.test.runner.AndroidJUnitRunner
```

`aThousandWorkoutsAreCountedInTime` writes what reading and counting take into
the log, under `Statistics`.

## The document and merging

`sync` is this app's version of `HippoTrophy/Sync`: everything of an account as
one JSON document (`SyncDocument`, format 3).

- `DocumentReader` makes the document of what is stored, `DocumentApplier` says
  what the store has to hold for a document, and `DocumentMerge` puts three
  states together. All three are pure; `StoreChanges` is what differs, row by
  row, and `DocumentStore` writes only that, in one transaction.
- A document of a newer format is refused (`SyncReadException.TooNew`). This app
  never raises the format; the iPhone app does.
- `DocumentStore.photosNeeded` says which photos have to be fetched before an
  `apply`. One that is still missing is in its report, and the record keeps the
  picture it had.
- The document says which build wrote its catalog, and the newer catalog wins.
  Here that is the iPhone build whose catalog this app was built with:
  `BuildConfig.CATALOG_BUILD`, which the build reads from the Xcode project.
  Build a version for others from a commit whose `Catalog.json` is that of a
  released iPhone build.
- Texts are the same when they look the same: `é` in one character or in two,
  as Swift compares them. They are kept and sent as they were written.

`DocumentMergeTest` runs every file in `export/merge/` and fails if there is one
it does not check. `DocumentReaderTest` and `DocumentApplierTest` compare with
`coverage-document.json` and `web-edited-document.json`, and `DocumentStoreTest`
does so on the device, with the real database.

## The sync

`SyncRun` is one run: fetch, merge into the store, upload. It knows the store
only as `SyncStore` and the server as `SyncServer`, so its tests run it in
memory and break it off at every step. What it remembers between runs is the
anchor: what both sides had in common, when each record was changed, and what
was asked of the user. `SyncFiles` keeps it in `files/sync`; a run that was
broken off, by whatever, is brought in order at the next start before anything
else writes into the store. So a change to the store has to be on the disk
when it is reported as saved, which is why `LibraryStore` sets `synchronous`
to `FULL`.

`ServerCenter` decides when a run starts and holds what the screens show. It
syncs when the app opens or is left, when a workout ends and when a list is
pulled down, never while a workout runs or something is being edited. A screen
that holds a draft says so in one line, before it reads anything, and so does
every dialog that is not on such a screen:

```kotlin
init { viewModelScope.launch { holdSync(services.sync.edits); … } }  // in a ViewModel
HoldsSync(services.sync.edits)                                       // in a composable
HoldsSync()                                                          // in a dialog
```

`Question` and the dialogs for a name and a day have it. The server's own pages
and cards are under `LooksAfterSync`, where a dialog holds nothing: its answer
asks for a run.

A screen that shows one record has to put up with the record being gone after
a sync, and closes then.

The token lies in `no_backup`, sealed with a key of the Android Keystore. A
phone set up from a backup has neither, and signs in anew. The password is not
kept.

What a server is reached by:

- `https`, with the certificates of the system and those the user installed,
  in release builds too. `http` only for this very device. `ServerAddress` and
  `res/xml/network_security_config.xml` say the same and change together.
- From Android 17 on (API 37, and an app that targets it) an address in the
  local network needs `ACCESS_LOCAL_NETWORK`, which Android asks for as
  "nearby devices". Without it a connection does not fail at once but after
  the timeout. The app explains it and asks when a server is set up whose
  address is local, and names it when a server cannot be reached. `localhost`,
  as over `adb reverse`, does not need it.

To try it, run the server (`web/server/README.md`), then:

```sh
adb reverse tcp:8080 tcp:8080     # and connect to http://localhost:8080
```

`src/sharedTest` holds what the tests on the computer and on the device both
use, among it `FakeSyncHTTP`, a server in the test's process that can lose an
answer, cut it short or be ahead.

## A new version of the database

What is on a device was written by some version of the app, and every later one
has to open it. So the database has versions, and `app/stores/` has a store of
each: `1.db`, with everything the app knew then, and `1.zip`, the backup it
made of that. `StoreFixtureTest` opens them all with today's app.
`StoreVersionsTest` turns red when the database is no longer the one its
newest store was written in, be it a table or a key inside a JSON column,
which Room does not look into.

A change to what is stored therefore takes these steps, all in one branch:

1. Change the entity, and raise `version` in `data/Database.kt`.
2. Add the step from the version before to `migrations` in
   `data/LibraryStore.kt`. For a new key inside a JSON column it does nothing,
   but it is there; a key that is renamed has to be renamed in the rows. A
   default for what is there already has to be true ("not said"), not just
   make the store open.
3. Have the coverage backup hold the new thing, or add it in
   `writeTheNewestStore` if no backup has it.
4. Build. Room writes `schemas/…/<version>.json`. If it rewrote the one of the
   version before, because the entity was changed first, take that back:
   `git checkout app/schemas/…/<version before>.json`.
5. Write the store, once, on Android 11 or later, and copy it here:

   ```sh
   ./gradlew connectedDebugAndroidTest \
     -Pandroid.testInstrumentationRunnerArguments.class=io.github.dernanne.hippotrophy.StoreFixtureTest#writeTheNewestStore \
     -Pandroid.testInstrumentationRunnerArguments.writeStore=true
   cp -n app/build/outputs/connected_android_test_additional_output/debugAndroidTest/connected/*/<version>.* app/stores/
   ```

6. Run all tests, on the computer and on the device. What the migration changes
   on purpose, `StoreFixtureTest` has to be told for the stores before.

A store that is written is never written again, whatever is found missing in
it: there are devices that hold one like it.

The app never starts over with an empty database. There is no destructive
migration, and `LibraryStore` keeps a damaged file, which Android would delete.
The app does not start then, and the file can still be rescued.

## Different from the iPhone app

- Reads backup format 31 only. Older files have to be exported again from a
  current iPhone app.
- An import adds to what is there; it cannot replace the workouts.
- What an import asks and what it does with the other exercises are on one page
  with its options. The field a value goes to is picked from a list of choices.
- The exercises to merge and the catalog exercise to move to are picked from
  the exercise list with its search and filters. An exercise is deleted on its
  page, not by swiping.
- The editor for exercises counts templates too when it says what a change
  does, and the review says which value will stand under another title.
- An exercise nobody has decided the sides of stays undecided when it is
  edited, until one is picked. There is no assistant for it.
- A photo can be taken from within the app, with the phone's camera app.
- A gym or machine is deleted on its page, not by swiping. A new gym is a name
  in a dialog. In a workout the machine is picked in the exercise's menu, those
  of other gyms further down in the same list.
- A photo picked for a new exercise or machine that is not saved yet is lost if
  Android ends the app in the background. What was typed is kept.
- Exercise lists cannot be imported, and there is no grid of exercises.
- Values that earlier imports left without a field are settled at the first
  start of the new version, and after every import; with a server, after the
  next sync.
- Sync goes over a HippoTrophy server only, not over WebDAV.
- Android may stop the app soon after it is left, and a sync with it. The next
  start goes on where it stopped.
- Every run reads the whole store and hashes its photos; nothing remembers
  that it has not changed. 60 photos of 400 kB take about 150 ms.
- A backup with an id that is not a UUID is refused, and the message names the
  entry.
- What a run cannot do has its own message where the iPhone has none: the same
  entry twice on the server, no access to the local network, no space left.
- An entry's id is unique in the whole store. A document with the same entry in
  two workouts is refused as a whole and nothing is written.
- Exercises and sets are put in another order on a page of their own, as on the
  iPhone, with TalkBack through the row's actions. A template is held for a
  moment and dragged.
- An exercise's history does not work out what one side lifted of a weight
  shared by both.
- The statistics are a tab of their own, and their settings stand among the
  others. The period of the heat map is picked from buttons, not a slider.
- The list of workouts has no summary of the week and no filter for a period.
- The right side's line in a progress graph is dashed, workouts with one side's
  weight are marked with a diamond, and a long history has no markers.
- The example in the explanation of the top weight is in the unit shown.
- No backup is made or read while a workout is being trained.
- Left and right are always one list. The editor has no Guide Through Workout
  and no Collapse Other Exercises.
- The clock of a set is in a notification of its own in place of a Live
  Activity. With instructions and notes hidden, the exercise's options have
  them; there is no note button.
- A forgotten workout ends when the app is next running, as of its last set.
  Until then its notification asks.
- Interval exercises are logged like any others, a set for each interval, each
  with its own clock. There is no timer that goes from one to the next, and no
  plan to edit as a whole.
- No health data and no watch. Heart rate and calories in a backup are kept,
  shown and exported again.
