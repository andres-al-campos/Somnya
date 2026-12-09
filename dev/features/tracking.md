# Tracking a night

Updated 2026-12-08 18:31, at 0.4.

Start tracking at bedtime with the phone on the mattress, and stop it in the
morning. Somnya records movement, breathing and heartbeat in 30-second windows
overnight, with the screen locked.

## Sub-features

- **Start Tracking / Stop Tracking**, one button on the main screen. While
  tracking, a live timer and the count of windows recorded so far.
- **From Shortcuts or Siri**: "Start Somnya Session" opens the app and starts
  tracking (for a Back Tap or a bedtime automation); "Stop Somnya Session"
  stops it without opening the app (for a wake-up alarm automation). Each has
  Siri phrases, such as "Start Somnya session".
- **Microphone card**: asks for the microphone, or says it's off and opens
  Settings. Without it, breathing isn't measured.
- **Guardrails**: at start, checks that the screen stays awake, motion and
  the microphone are running, and that it's a real device. A failed one shows
  a warning with how to fix it; tracking goes on.
- **Short recordings**: a night of 30 minutes or less asks whether to save or
  discard it.
- **Auto-stop on pickup**: once the phone has lain on the bed for 2 hours,
  picking it up for a minute (two windows off the bed in a row) marks a
  possible end, and recording carries on. If it doesn't settle for 5 minutes
  within the next 15, the night ends at the pickup. If it settles, the night
  goes on, and ends at the last movement after 2 hours with none, or at the
  pickup if nothing moved at all. Anything recorded after that end is deleted.
  Stop with no movement since a pickup also ends the night at the pickup.
  Why: turning off the alarm and going back to sleep is a normal morning, and
  the owner wants it recorded (2 Nov, reversing 29 Oct). The occupied and empty
  bed still can't be told apart by breathing or loudness (control on 31 Oct),
  so it goes by movement, which only needs judging afterwards.
  `night_end` in `analysis/somnya_analyze/autostop.py` is the reference: on 138
  nights of 3 hours or more, ends more than 15 min before the estimated wake
  went from 8 to 2. The 5 minutes are the owner's; 15 minutes and 2 hours are
  guesses from a dozen mornings with up to 62 min between movements.
  `tests/pickup-detector.sh` checks the morning cases.
- **A fall off the bed waits for the pickup**: free fall (the gravity-removed
  accel near 1 g for 0.125 s) then an impact over 2.5 g within half a second
  marks a fall. On the floor the phone can't feel the sleeper, so its
  stillness no longer ends the night: the next pickup does, judged like any
  other pickup, and the time between is saved as floor time, which the
  night's analyses leave out and the night view shows as "Phone on the floor
  …, not measured". Why: a fall at 5:40 on 8 Dec ended the night there and
  deleted the rest, though the owner slept until 7:40. On 37 nights the rule
  fired only on the one real fall (5 Dec); the barometer drifted more within
  two minutes than a bed is high. `tests/fall-detector.sh` checks the two
  recorded falls and two hard pickups.
- **An alarm doesn't end capture**: an alarm or call stops the microphone, and
  with nothing recording iOS suspends the app about half a minute later. 15
  nights ended that way, most at 7:35. The app now restarts the mic when the
  interruption ends and keeps trying meanwhile. Whether iOS allows that from
  the background is not yet confirmed on the phone. The first version aborted
  the app while retrying, so a tap now waits until the input can take one;
  `tests/audio-tap-guarded.sh` holds every tap to that.

- **Start and Stop don't hold the screen**: the live session keeps its own list
  of saved windows, so nothing on the way to Stop reads the night from the store.
  `tests/session-manager-no-store-reads.sh` holds that.

## How to get to it

Open Somnya; the button is on the main screen. Or run the Start Somnya
Session shortcut.

## Driving it

Crash, CPU and memory-kill reports for a failed night: `xcrun devicectl device info files
--device <udid> --domain-type systemCrashLogs`.

No check yet. Capture needs the phone's accelerometer and microphone through a
locked night, which a simulator doesn't have, and there's no test target. A
start/stop drive in the simulator could check the session record and the
short-recording prompt.

By hand only: a real night on the phone, then its detail.

## Gotchas

- A fall in the first 2 minutes is taken for the phone being dropped onto the
  bed to start, so a staged fall test has to wait 2 minutes after Start. A
  phone that lands face up at its bed angle shows almost no tilt change; only
  the accel envelope sees the fall.

- Overnight capture depends on the `audio` background mode keeping the app
  alive with the screen locked (see `AGENTS.md`). If a night records nothing,
  check that first.
- The Start shortcut has to open the app, because capture must run in the
  app's own process. The Stop shortcut deliberately doesn't.
- A session whose capture died is closed at its last window and marked
  truncated in History: at the next launch after a crash, or, if the app was
  only suspended, when it next comes to the front or is stopped or started
  and no window has landed for 10 minutes. On 42 of 130 nights (Jun–Oct
  2026) capture stopped about half an hour after waking, and before this the
  session stayed open until the next Stop, up to 23 hours later.
- The main screen is a scaffold: it still says "v0.4 scaffold", and the
  planned single-scroll summary isn't built.
