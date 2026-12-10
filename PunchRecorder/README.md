# PunchRecorder

Streams accelerometer + gyroscope data from Apple Watch to iPhone, records labeled windows,
and exports them as CSV in the folder-per-label layout Create ML's Activity Classifier expects.

## Setup
1. Open `PunchRecorder.xcodeproj`.
2. Project → Build Settings → change `BASE_BUNDLE_ID` (one place; the watch ID derives from it).
3. Signing & Capabilities → pick your Team for **both** targets.
4. Run the `PunchRecorder` scheme on your iPhone (installs the watch app too), or run
   `PunchRecorderWatch` directly on the watch while debugging.

## Use
1. On the watch, tap **Stream** (first run asks for Health access → needed for the workout
   session that keeps sampling alive with your wrist down).
2. On the iPhone, pick a label, optionally enable countdown / fixed duration, tap **Record**.
   The watch taps your wrist on countdown, start and stop.
3. Recordings → share menu → **Export All as ZIP**, or grab the `Recordings` folder from
   Finder (iPhone → Files → Punch Recorder) / the Files app.

## Data
`Recordings/<label>/<label>_NNN.csv` (numbered per label: `_001`, `_002`, …), ~100 Hz:

| column | meaning |
|---|---|
| timestamp | seconds since start of the recording |
| accX/Y/Z | user acceleration, gravity removed (g) |
| gravX/Y/Z | gravity vector (g) — raw accelerometer = acc + grav |
| gyroX/Y/Z | rotation rate (rad/s) |

In Create ML, select the nine `acc*`, `grav*` and `gyro*` columns as features (not
`timestamp`). Set Create ML's Sample Rate to 100 (Hz) to match the watch. It still assumes
evenly spaced rows (it doesn't read `timestamp`), so recordings with gaps should be discarded.
Check whether your version's Prediction Window Size is in samples or seconds (at 100 Hz,
50 samples = 0.5 s).
