# Exercise Reminders Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Per-exercise reminders (time + weekdays + amount) that raise a sticky Android notification whose Done button logs the amount.

**Architecture:** Reminders live in a new SQLite table owned by `LedgerRepository`. A `ReminderScheduler` (wrapping `flutter_local_notifications`) rebuilds all weekly OS schedules from the DB whenever reminders/exercises change. Notification actions are routed through one pure function `handleReminderAction` that writes the log, used by both the foreground and background callbacks.

**Tech Stack:** Flutter 3.44 / Dart 3.12, sqflite, flutter_local_notifications ^23.2.0, timezone ^0.11.2, flutter_timezone ^5.1.1.

**Spec:** `docs/superpowers/specs/2026-12-16-exercise-reminders-design.md`

## Global Constraints

- Weekday bitmask: Monday = bit 0 … Sunday = bit 6 (`1 << (DateTime.weekday - 1)`); valid masks 1–127.
- Notification text: title = exercise name, body = amount via existing `format.dart` helpers (e.g. "15 reps", "15 reps × 10 kg", "1 min 30 s"). Actions: `done` labelled "Done", `skip` labelled "Skip".
- Notification is `ongoing: true, autoCancel: false`, no timeout.
- OS notification id per schedule = `reminderId * 10 + weekday` (weekday 1–7).
- Archived exercises' reminders are not scheduled; deleting an exercise cascades to reminders.
- Schema version 3; upgrades add only. Backup `formatVersion` 2; version 1 still imports.
- All existing tests keep passing; `flutter analyze` clean; `dart format` clean.

## Review Focus

- Reminder with no days selected: Save refused with "Pick at least one day" (Task 4 test).
- Done tapped after the reminder was edited or deleted: logs the amount shown in the notification (payload), never crashes (Task 3 test).
- Done tapped for an exercise that was deleted: nothing logged, no crash (Task 3 test).
- Done tapped twice quickly (foreground + background race): at most one log per tap is acceptable; handler must not throw on a missing notification (Task 3 test: handler is idempotent with respect to cancel).
- Import of a v1 file (no `reminders` key) and merge of identical reminders: v1 imports, duplicates skipped (Task 5 tests).

---

### Task 1: Reminder model, schema v3, repository CRUD

**Files:**
- Modify: `lib/models.dart`, `lib/data/repository.dart`
- Test: `test/reminder_repository_test.dart`

**Interfaces:**
- Produces:
  - `class Reminder { int? id; int exerciseTypeId; int hour; int minute; int days; int? reps; double? weightKg; int? durationSeconds; }` with `copyWith`, `fromRow`, `toRow`, `==`/`hashCode`, `bool firesOn(int weekday)`, `List<int> get weekdays`.
  - `LedgerRepository.reminders({int? typeId}) -> Future<List<Reminder>>` (ordered by hour, minute)
  - `LedgerRepository.saveReminder(Reminder) -> Future<Reminder>`
  - `LedgerRepository.deleteReminder(int id) -> Future<void>`
  - `LedgerRepository.exerciseType(int id) -> Future<ExerciseType?>`
  - All write methods notify listeners.

- [ ] **Step 1: Failing tests** — `saveReminder` round-trips; `reminders(typeId:)` filters and sorts by time; deleting an exercise with no logs deletes its reminders (cascade); `firesOn(DateTime.monday)` true for days=0b0010101 (Mon/Wed/Fri) and false for Tuesday; upgrading a v2 database (create with `version: 2` schema manually, reopen with `openLedgerDatabase`) keeps data and creates `reminders`.
- [ ] **Step 2: Run** `flutter test test/reminder_repository_test.dart` — FAIL (Reminder undefined).
- [ ] **Step 3: Implement.** Table: `reminders(id PK, exercise_type_id INTEGER NOT NULL REFERENCES exercise_types(id) ON DELETE CASCADE, hour INTEGER NOT NULL, minute INTEGER NOT NULL, days INTEGER NOT NULL, reps INTEGER, weight_kg REAL, duration_seconds INTEGER)`; created in `_createSchema` and in `_upgradeSchema` when `oldVersion < 3`. `_schemaVersion = 3`.
- [ ] **Step 4: Run** full `flutter test` — PASS.
- [ ] **Step 5: Commit** "Add reminders table and repository methods".

### Task 2: Scheduler

**Files:**
- Create: `lib/notifications/reminder_scheduler.dart`
- Test: `test/reminder_scheduler_test.dart`

**Interfaces:**
- Consumes: Task 1 repo methods.
- Produces:
  - `abstract class NotificationGateway { Future<void> scheduleWeekly({required int id, required int weekday, required int hour, required int minute, required String title, required String body, required String payload}); Future<void> cancelPending(); }`
  - `class ReminderScheduler { ReminderScheduler(LedgerRepository repo, NotificationGateway gateway); Future<void> rescheduleAll(); }` — cancels all *pending* (not shown) schedules, then schedules one per (reminder, weekday) for non-archived exercises.
  - `String describeReminderAmount(ExerciseKind kind, Reminder r)` in `lib/logic/format.dart`.
  - `ReminderPayload { int typeId; int? reps; double? weightKg; int? durationSeconds; String encode(); static ReminderPayload? decode(String?) }` in the same file as the scheduler.
- [ ] **Step 1: Failing tests** with a fake gateway recording calls: Mon/Wed/Fri 11:00 reminder → 3 schedules with ids `r*10+1, r*10+3, r*10+5`, title "Push ups", body "15 reps"; archived exercise → 0 schedules; `cancelPending` called before scheduling; payload round-trips through `encode`/`decode`; `decode('junk')` → null.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** "Add reminder scheduler".

### Task 3: Action handling, plugin wiring, Android setup

**Files:**
- Create: `lib/notifications/local_notifications.dart` (real `NotificationGateway` using `flutter_local_notifications`; init, permissions, callbacks)
- Modify: `lib/notifications/reminder_scheduler.dart` (add handler), `lib/main.dart`, `lib/ui/home_screen.dart` (reload on resume), `pubspec.yaml`, `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`
- Test: `test/reminder_action_test.dart`

**Interfaces:**
- Produces:
  - `Future<bool> handleReminderAction(LedgerRepository repo, {required String? actionId, required String? payload, DateTime Function() now = DateTime.now})` — on `done` with a valid payload for an existing exercise, saves a `LogEntry` with payload amounts at `now()`, returns true; otherwise returns false and writes nothing. (Cancelling the shown notification is done by the caller via plugin `cancel(id)`, never inside this function.)
  - `Future<ReminderScheduler> initNotifications(LedgerRepository repo)` in `local_notifications.dart`: initialises timezone, plugin, Android channel "reminders", requests notification + exact alarm permission, registers foreground handler (calls `handleReminderAction` then `cancel`) and a top-level `@pragma('vm:entry-point')` background handler (opens DB via `openLedgerDatabase`, calls `handleReminderAction`, closes DB). Body tap with no action just opens the app.
- [ ] **Step 1: Failing tests** — `done` logs 15 reps at fixed `now`; `skip` logs nothing; `done` with payload for a deleted exercise returns false; invalid payload returns false; weighted payload logs reps + weight; timed payload logs duration.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement** handler, gateway, `main.dart` (init + `rescheduleAll()` on start and on every repo change, debounced to one call per microtask), HomeScreen calls `repo.notifyChanged()` on resume. Android: `POST_NOTIFICATIONS`, `SCHEDULE_EXACT_ALARM`, `RECEIVE_BOOT_COMPLETED`, plugin receivers (`ActionBroadcastReceiver`, `ScheduledNotificationReceiver`, `ScheduledNotificationBootReceiver`) per plugin README; `isCoreLibraryDesugaringEnabled = true` + `coreLibraryDesugaring` dependency.
- [ ] **Step 4: Run** `flutter test`, `flutter analyze`, `flutter build apk --debug` — all succeed.
- [ ] **Step 5: Commit** "Wire reminder notifications into the app".

### Task 4: Reminders UI

**Files:**
- Create: `lib/ui/reminders_screen.dart`
- Modify: `lib/ui/config_screen.dart` (menu item "Reminders"; subtitle appends " · N reminders" when N > 0)
- Test: `test/reminders_screen_test.dart`

**Interfaces:**
- Consumes: Task 1 repo; `describeReminderAmount`.
- Produces: `class RemindersScreen extends StatefulWidget { RemindersScreen({required LedgerRepository repo, required ExerciseType type}); }`
- Screen: list tiles "11:00 · Mon, Wed, Fri" / subtitle amount; FAB "Reminder" opens dialog; tap edits; trailing delete icon. Dialog: time tile (showTimePicker), seven `FilterChip`s labelled M T W T F S S (none selected by default), amount fields by kind (weighted weight prefilled from `lastLogForType`).
- [ ] **Step 1: Failing tests** — add reminder 11:00, Mon/Wed/Fri, 15 reps → appears in list and repo; saving with no days shows "Pick at least one day" and saves nothing; saving with 0 reps shows "Enter a number of reps"; delete removes it; config tile shows "1 reminder".
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** full suite — PASS.
- [ ] **Step 5: Commit** "Add reminders screen".

### Task 5: Backup + README

**Files:**
- Modify: `lib/data/backup.dart`, `README.md`
- Test: `test/backup_test.dart`

- [ ] **Step 1: Failing tests** — export includes `reminders: [{hour, minute, days, reps…}]` under each exercise and `formatVersion: 2`; export→replace-import round-trips reminders; merge of the same file twice adds reminders once; a v1 file (no reminders) still imports; invalid `days` (0 or >127) → FormatException.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement**; replace mode deletes reminders too (cascade covers it). README: feature bullet, code layout rows, schema v3, permissions note.
- [ ] **Step 4: Run** full suite, analyze, format — PASS.
- [ ] **Step 5: Commit** "Include reminders in backups; document reminders".
