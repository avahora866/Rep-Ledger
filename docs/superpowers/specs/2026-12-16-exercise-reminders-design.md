# Exercise reminders: design

## Intent

Spread a daily goal across the day in fixed chunks (e.g. 45 push ups as
3 × 15) and log each chunk with a single tap from a phone notification.

## What the user gets

- Each exercise can have any number of **reminders**. A reminder is:
  a time, a set of weekdays (e.g. Mon/Wed/Fri), and an amount (reps; reps +
  weight; or a duration, matching the exercise's kind).
- At that time on those days, an Android notification appears:
  "Push ups — 15 reps" with **Done** and **Skip** buttons.
- **Done** logs that amount at that moment, even if the app is closed, then
  clears the notification. **Skip** clears it and logs nothing. Tapping the
  body opens the app.
- The notification does not time out or clear itself. It is marked ongoing
  so it is as sticky as Android allows (Android 14+ still lets the user swipe
  it away; swiping logs nothing).
- Reminders for archived exercises don't fire. Deleting an exercise deletes
  its reminders.
- Reminders are included in export/import.

## Approaches considered

1. **`flutter_local_notifications` weekly schedules (chosen).** One OS
   alarm per (reminder, weekday) using `zonedSchedule` with
   `matchDateTimeComponents: dayOfWeekAndTime`. The OS fires them with the
   app closed and they survive reboot. Done/Skip are notification actions;
   Done runs a background handler that writes the log to SQLite.
2. Background worker (`workmanager`) checking every N minutes: imprecise
   timing (15 min minimum, battery-throttled). Rejected.
3. In-app banners only: user rejected — must work with the app closed.

## Decisions

- Phone notifications, with weekday selection (user's decisions).
- My calls:
  - Storage: new `reminders` table (schema v3): `exercise_type_id`
    (cascade delete), `hour`, `minute`, `days` (bitmask, Mon = bit 0),
    `reps`, `weight_kg`, `duration_seconds`.
  - UI: a **Reminders** screen per exercise, opened from the exercise's
    menu on the config screen; the config tile subtitle shows the count.
    Add/edit dialog: time picker, M T W T F S S toggle chips, amount fields
    (weight prefilled from the last log for weighted exercises).
  - After any change to reminders or exercises, and on app start, all
    pending schedules are rebuilt from the database.
  - The Done action carries the amount in its payload, so it still logs
    correctly if the reminder was edited after the notification fired.
  - When Done is handled while the app is open, the day view refreshes;
    when handled in the background, the day view reloads on resume.
  - Backup format v2 adds `reminders` per exercise; v1 files still import.
    Merge skips identical reminders.
  - Android: notification + exact-alarm permissions, boot receiver, core
    library desugaring (required by the plugin).

## Non-goals

- Snoozing, per-date one-offs, iOS.
- Tracking whether a reminder was skipped.

## Left to the builder

Exact widget layout, notification channel naming, icon.
