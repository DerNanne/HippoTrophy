# export

What HippoTrophy Web, the web app for the big screen in `web/`, takes from
this app instead of drawing or counting it a second time. Written by
`HippoTrophyTests/Export/WebExportTests.swift`; the web app reads the files
here and tests its own code against them (`npm test` in `web/client/`).

- `outlines.json` — the body outlines of the muscle heat map, as SVG path
  data in a 200 × 440 box: each figure (male, female) from the front and the
  back. Draw `hairBehind`, then `body`, then `muscles`, then `hair`.
- `coverage-backup.json` — `HippoTrophyTests/Backup/CoverageBackup.json`
  imported and exported again: the backup an iPhone holding it would upload,
  catalog exercises settled. The web app reads this one.
- `coverage-document.json` — the same store as the document the devices of
  one person share (sync format 3, `HippoTrophy/Sync/SyncDocument.swift`), as
  `DocumentReader` reads it, with days counted in UTC: records in tables under
  their ids, naming each other by id. The ids an import gives at random are
  numbered here, so the file is the same on every run; the first group of an
  id says what it is of (1 an own exercise, 2 a machine, 3 a gym, 4 an entry,
  5 a set, 6 a superset). The web app's view of this file has to be
  `coverage-backup.json`, but for what a document does not carry: the order
  exercises were made in, the numbers of the photos, the hour a planned day
  began.
- `coverage-expected.json` — what the app makes of `coverage-backup.json`,
  counted at `now` in UTC with
  weeks from Monday: each workout's sets, the sets a day, the sets per muscle
  group for every heat-map period (all categories, and Strength alone), and
  the progress points of every exercise for every metric it offers and its
  personal records. Weights
  are in kilograms.
- `coverage-document-merges.json` — merges of own exercises: into a catalog
  exercise, into an own one with a field more, into one that takes a field
  over, and one of an exercise with a photo. Each names the two, says where
  the app suggests each field goes, and holds the own exercises after it and
  the templates and workouts that are not as in `coverage-document.json` any
  more. The web app writes a merge into the document itself.
- `coverage-document-imports.json` — a backup brought into the document, before
  and after: `coverage-backup.json` with its photos into a store that has some
  of its names already, with the exercises of the file and without, and into an
  empty one; a small backup (`file`) of the corners that one does not
  reach, `HippoTrophyTests/Export/OddImport.swift`; and one with every way an
  exercise of a file may meet one that is here, `MixedImport.swift`, without
  answers, with every question answered `catalog`, with every one answered
  `own`, and without My Exercises (`myExercises`). `questions` is what the
  user is asked, word for word, with the `answer` and the field `picked`;
  `review` what happens to the other exercises: they are the `catalog`'s
  (unless `keepsOwn`), the user's `own` beside it, a `merge` into the user's
  own of that name (or another one, where it says what it `becomes`), or
  `another` because they cannot be merged. The catalog is left out: it is the
  one of `coverage-document.json`, but with the fields of `pull-up` in the
  catalog's own order, Weight first. Ids an import gives at random are not to
  be compared; names and places are.
- `field-fits.json` — the rule all of that goes by, case by case: a field is
  known by its title and kind, never by its key. `fields`: which of `target`
  each of them is — `sure`, `maybe` one of these, or `nowhere`. The one
  exception is `isOneExercise`: what was logged with an own exercise belongs
  to its field of the same key and kind whatever that is called now, if the
  key was drawn at random (`f_` and eight hex digits). `catalog`:
  whether an exercise is the catalog's, and why not. `own`: which of the
  user's own exercises it becomes, by name. `entries`: what an entry has
  logged, as the fields it would take, and where it goes. Written down in
  `HippoTrophyTests/Exercises/FieldFitCases.swift`.
- `coverage-extra-values.json` — a store as imports up to build 38 left it,
  with values their exercise has no field for, before and after the app
  settled them (`HippoTrophy/Exercises/ExtraValues.swift`), as documents. An
  app with a store of its own does the same; the web app gets the result. The
  catalog is left out, and the ids of new own exercises are not to be
  compared; the keys of their fields are.
- `coverage-timed-sets.json` — the sets of the store that were timed with the
  clock, each with a range of durations typed into it, or none: the heart rate
  the set then says (`heartRate`) and the one its clock notes for itself
  (`noted`), as `TimedSet.measure` has it. `typed` is a heart rate put in by
  hand before. The web app averages the same way when a duration
  is corrected there.
- `planned-expiry.json` — planned workouts and a day each: whether, and as of
  when, the app has moved them to Recently Deleted by then.

- `merge/` — the merge of two versions of a document, a file a case: the
  document both began with (`base`), this device's (`own`), the server's
  (`server`), and what `DocumentMerge` makes of the three — the `result` and
  the `report`, or the `problem` it ends with. Small documents made by hand
  in `HippoTrophyTests/Sync/DocumentMergeCases.swift`; the first letter of an
  id says what it is of (e an own exercise, a a machine, c a gym, 7 a
  template, d a workout, f an entry or a set). The web app's `mergeDocuments`
  has to make the same of every file. `everyMergeFileIsACase` fails when a
  file is left behind whose case is gone.

One file goes the other way:

- `web-edited-document.json` — `coverage-document.json` after every kind of
  edit the web app knows, a merge of exercises and an import among them, written by `web/client/test/export.test.ts`. The
  app's `DocumentApplierTests` applies it and has to read the same document
  again: what it read differently, it would send on as a change of its own.
  Written anew with `WRITE_WEB_EXPORT=1 npm test -- export` in `web/client/`.

`exportIsCurrent` fails when the app counts or draws differently from these
files. If the change is meant, write them anew, and bring the web app along
in the same branch where its tests then fail:

```
TEST_RUNNER_WRITE_WEB_EXPORT=1 xcodebuild test -project HippoTrophy.xcodeproj \
  -scheme HippoTrophy -destination 'platform=iOS Simulator,name=iPhone 17' \
  '-only-testing:HippoTrophyTests/WebExportTests/writeTheExport()'
```
