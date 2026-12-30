# HippoTrophy for Android

The native Android version, in Kotlin with Jetpack Compose and Room. It is
being built step by step. So far it logs workouts with ratings, supersets, a
rest timer and what was done the last time, keeps templates and planned
workouts, has the user's own exercises beside the catalog's, gyms with their
machines, and photos of machines and own exercises, shows an exercise's history
with its records, and imports and exports the iPhone app's backups. The graphs
come later. Of the sync there is the part that needs no network: the document
and the merging.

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
| `model`   | Room entities and the values of a set                         |
| `backup`  | Reading, planning, importing and exporting backup files       |
| `exercises` | Editing, merging and reviewing exercises, and where their values go when they change |
| `catalog` | The catalog and how it is matched with the exercises on file  |
| `data`    | The database, `Library`, which applies changes to it, settings |
| `gyms`    | Names, order and what a deletion does, for gyms and machines  |
| `photos`  | The part of a photo that is shown, and what an edit does to it |
| `training`| The rules of logging, and `Training`, the workout running     |
| `rest`    | The rest on the lock screen and the alarm at its end          |
| `sync`    | The store as a document, back into the store, and merging     |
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

## The document and merging

`sync` is this app's version of `HippoTrophy/Sync`: everything of an account as
one JSON document (`SyncDocument`, format 3). Nothing in the app calls it yet.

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
  start of the new version, and after every import. There is no sync to wait
  for yet.
- An entry's id is unique in the whole store. A document with the same entry in
  two workouts is refused as a whole and nothing is written.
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
- No health data and no watch. Heart rate and calories in a backup are kept,
  shown and exported again.
