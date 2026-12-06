# Prayer notification maintenance and recovery

Android prayer occurrences keep one stable ID per local calendar date and
prayer. Location and time changes therefore replace the existing occurrence
through Awesome Notifications' same-ID `PendingIntent` instead of creating a
second generation. This avoids generation growth and keeps the normal horizon
near 70 prayer schedules (plus reminders and any bounded legacy/stale entries).
Before adding new IDs, reconciliation refuses a plan that would exceed the
Android limit of 500 scheduled notifications.

Android cannot atomically commit many AlarmManager operations together with the
plugin's persisted schedule records. The app therefore favors keeping one usable
alarm per occurrence over retaining a complete old-location snapshot: a failed
multi-occurrence replacement can temporarily leave some occurrences updated
and others at their prior times. It does not claim an all-or-nothing swap.

Before changing schedules, reconciliation stores a pending stage and target
fingerprint in SharedPreferences. Stages are `replacing` and
`cleanup_pending`. It commits the normal fingerprint and clears the journal
only after all desired entries are listed and verified and obsolete prayer
entries are absent. A later reconciliation always lists actual schedules and
recomputes the desired plan, so it can repair either stage after process death;
the journal is not used to skip work. Failed Android reconciliations request a
unique Workmanager one-off with KEEP semantics and exponential retry from 15
minutes. Clock, timezone, boot, package-replacement, and failure-repair requests
share the same unique work name, so they coalesce instead of creating parallel
one-off chains. The existing 24-hour periodic task remains the fallback.

The Android receiver enqueues that same Dart maintenance task after clock,
timezone, boot, and package-replacement broadcasts. It does not calculate times
or access location. Workmanager may defer execution; these events do not promise
an immediate refresh. Returning to the foreground also reconciles saved
settings. iOS continues to use its existing repeating prayer notifications.
