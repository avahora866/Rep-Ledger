# Rep Ledger

A Flutter app for logging exercises, stored locally in SQLite. It's for anyone
who wants a fast, offline, no-account way to record sets during the day
(reps, weights or holds) and see each day's totals at a glance.

## Features

- **Quick logging**: tap **Log**, pick an exercise (most recently used first), and
  the form is prefilled with what you did last time. Three kinds of exercise:
  - **Reps**, e.g. 10 push ups
  - **Reps + weight**, e.g. 10 dumbbell curls at 10 kg (− / + step 2.5 kg)
  - **Duration**, e.g. hamstring stretch for 30 seconds, entered as minutes
    and seconds (− / + step 5 s)
- **One-tap repeat**: the ⊕ on any entry or group logs another set with the
  same values. On today it's timestamped now; on a past day it goes one
  minute after that exercise's last set (never past midnight). Undo is offered.
- **Day navigation**: swipe left/right, use the arrows, tap the date to pick
  one, or jump back to today. "Today" rolls over at midnight and when the app
  is resumed.
- **Grouping**: each day, all logs of the same exercise collapse into one
  section showing totals (reps, weight range, volume, or total time).
  Expand to see each set.
- **Daily goals**: optionally give an exercise a daily goal (e.g. 50 reps or
  a 1 minute plank) in the config screen. Its section on the day view turns
  blue at half the goal and green once it's reached.
- **Edit / delete**: tap an entry to edit it; long-press to delete (with undo).
  The edit sheet also has a Delete button (no undo).
- **Config screen** (⚙): add, rename, archive or delete exercise types.
  Names are unique, ignoring case. Archived exercises keep their history but
  are hidden from the log picker. Only exercises with no logs can be deleted.
  An exercise's measurement kind is locked once it has logs.
- **Import / export**: a JSON file containing all exercises and logs. Logs
  refer to exercises by name, so files move between installs. Import checks
  the whole file before writing anything and applies it in one transaction.
  It can *merge* (adds new exercises and logs, skips exact duplicates, and
  aborts if an exercise's kind differs from the file) or *replace* everything
  (asks for confirmation first).

A fresh install starts with three exercises: Push ups, Dumbbell curls and
Hamstring stretch.

## Tech stack

- Flutter (built with 3.44.9 stable / Dart 3.12.2) with Material 3, Android target
- [`sqflite`](https://pub.dev/packages/sqflite) for storage
- [`file_picker`](https://pub.dev/packages/file_picker) for import/export files
- [`intl`](https://pub.dev/packages/intl) for date formatting
- Tests: `flutter_test` plus `sqflite_common_ffi` (in-memory SQLite on the host)

## Code layout

| Path | Purpose |
| --- | --- |
| `lib/main.dart` | Opens the database and starts the app |
| `lib/models.dart` | `ExerciseType`, `LogEntry`, `ExerciseKind` |
| `lib/data/repository.dart` | SQLite schema, migrations and all reads/writes (`LedgerRepository`, a `ChangeNotifier` that screens listen to) |
| `lib/data/backup.dart` | JSON import/export |
| `lib/logic/grouping.dart` | Per-exercise grouping, totals and goal status |
| `lib/logic/format.dart` | Display strings |
| `lib/ui/home_screen.dart` | App bar, day paging, Log button |
| `lib/ui/day_view.dart` | One day's grouped logs |
| `lib/ui/log_sheet.dart` | Add / edit log bottom sheet |
| `lib/ui/config_screen.dart` | Exercise types, goals, import/export |
| `android/` | Android project (the only platform folder) |
| `test/` | Unit and widget tests |

The database file is `rep_ledger.db` in the platform's databases directory.
The schema is at version 2 (v2 added the optional `goal` column), and older
databases are upgraded in place.

## Setup and running

Requirements: the Flutter SDK (3.44 or newer, Dart ≥ 3.12.2), plus the
Android SDK and a device or emulator to run the app.

```bash
flutter pub get
```

```bash
flutter run
```

To build an APK:

```bash
flutter build apk --release
```

There is no configuration: no environment variables, API keys or accounts.
All data stays on the device.

## Tests

```bash
flutter test
```

Tests use `sqflite_common_ffi` with an in-memory database, so they run on the
host without a device or emulator. Lint and format checks:

```bash
flutter analyze
```

```bash
dart format --output=none --set-exit-if-changed lib test
```

## Known limitations

- Android only. There are no iOS, web or desktop platform folders.
- Weights are in kilograms only. Dates and labels are English only.
- No sync or automatic backup. Use export to keep a copy.
- The release build is signed with the debug key and uses the placeholder
  application id `com.example.rep_ledger_v2`, so it isn't ready for a store.
- Import checks the file's structure but not its values: negative or zero
  reps, or a weight on a reps-only exercise, are imported as they are.
- No history or progress view across days, beyond paging day by day.
