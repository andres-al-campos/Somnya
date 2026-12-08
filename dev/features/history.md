# History

Updated 2026-12-08 11:09, at 0.4.

Every recorded night, newest first, and a way to get them off the phone for
analysis.

## Sub-features

- A list of nights with date, length and window count. The night being
  recorded is marked ACTIVE, one where tracking stopped unexpectedly
  TRUNCATED, and an exported one with a cloud tick.
- Tap a night for its detail ([A night's detail](night-detail.md)).
- **Export new** (nights not yet exported) or **Export all**, as a zip of one
  JSON file per night, through the share sheet. Exported nights are marked.
- **Sync to <folder>**: pick a folder once (**Choose sync folder…**), then one
  tap writes every finished night the folder doesn't have yet, one plain JSON
  file each. Meant for the Mac's `analysis/sessions/` shared over SMB and
  connected in the Files app, so nights reach the Mac over the local network
  with no share sheet and no unzipping. A night already there as `.json.gz`
  (`scripts/compress-sessions.sh` compresses the Mac's copies) counts as
  synced.
- **Storage stays bounded**: the 30 most recent nights keep their raw sensor
  streams (the accel, gravity and microphone envelopes, plus the gyro
  envelope on nights before Nov 2026; ~99% of a night's space). A night from
  Nov 2026 on stores its accel envelope as raw Float32 bytes, 3.9 KB a window
  against 19 KB before, so a month of raw streams settles near 250 MB as older
  nights age out (estimated from window sizes, not yet measured on the phone). At each
  launch and when a night ends, every night's results are saved, and older
  nights drop their streams and keep their per-window
  numbers and saved results, so every screen still shows them; only
  re-running breathing on them is lost, and heart rate on nights from before
  Nov 2026 (later ones keep their small heart segments). Skipped while a night
  is recording, and Start never waits for it: it stops as soon as a night starts,
  and the next launch or night's end carries on. After each night it gives the
  freed space back to the phone in ~4 MB steps on a connection of its own.
  Left to the store, that reclaiming happens inside whichever save comes
  next: on a copy of the phone's store with 600 MB free, Start took 4.7 s
  and launch froze 7 s; after the background reclaim, Start took 88 ms, and
  1.2 s tapped mid-cleanup of a night with 500 MB to give back. The setting is `SomnyaConfig.rawRetentionNights`.
- Swipe to delete a night.

## How to get to it

Main screen → History. The button shows how many nights there are.

## Driving it

No check yet. There's no test target, and a night can only be recorded on a
phone.

By hand only: export a night and open it with `analysis/`. For sync: share
`analysis/sessions/` from the Mac (System Settings → General → Sharing → File
Sharing), connect to it in Files (⋯ → Connect to Server →
`smb://<mac>.local`, Registered User), choose it as the sync folder, tap Sync,
and check the files land on the Mac.

## Gotchas

- Sync decides what's missing from the folder's contents, not `exportedAt`,
  so files deleted on the Mac come back on the next sync. It also stamps
  `exportedAt`, so Export new skips synced nights.
- A night first synced after it fell out of the last 30 arrives without its
  raw streams. Sync at least monthly to keep the Mac's archive whole.
- Dropping the streams doesn't shrink the database file; the space is reused
  by later nights, so it stops growing instead.
- The sync folder is a security-scoped bookmark into the Files connection.
  Turning the phone off and on dropped that connection (Dec 2026): the server
  had to be connected again in Files and the folder set up again. If Sync says
  it can't reach the folder, opening the share once in Files reconnects it;
  after re-adding the server, choose the folder again. Whether a Mac restart
  does the same is unverified.
- Resolving that bookmark waits on the network while the Mac is asleep, so it
  only happens off the main thread, when Sync is tapped
  (`tests/bookmark-off-main.sh`). The menu shows the folder's name, saved when
  it was picked. Resolved on the main thread as History opened, it made the
  History button do nothing for a while.

- Export is JSON only. A CSV writer for the 30-second windows exists in the
  code but nothing calls it.
- Exports are for `analysis/` on the Mac; exported nights land in
  `analysis/sessions/`, which is gitignored as personal data.
