# Models

## PunchClassifier_v1.mlmodel

Copied from `PunchTrainer.mlproj` model source **"Full Set 1 copy 7"** on 2026-12-10
(md5 starts `bd190f5e`).

**Classes:** `punch_downward`, `punch_center`, `punch_upward`, `no_punch`

**Inputs:** windows of 30 samples at 100 Hz (0.3 s) of the nine features
`accX accY accZ gravX gravY gravZ gyroX gyroY gyroZ`, in the same units as the
PunchRecorder CSVs (acc/grav in g, gravity removed from acc; gyro in rad/s).

**Create ML settings:** iterations 30 · batch size 30 (from the saved settings; may have been
20 at training time) · prediction window 30 · sample rate 100.

**Training data:** `Data/Balanced` — built from `Recordings/` (305 recordings) with
```
python3 Tools/trim_punches.py Recordings Data/Balanced --balance
```
(defaults: 0.15 s before / 0.25 s after the acceleration peak, min peak 1 g, window 30,
seed 42) → 263 files: 80 center, 57 downward, 60 upward, 66 no_punch.

**Test data:** `Data/TestBalanced` — built the same way from `Test/` (41 recordings, no overlap
with training) → 41 files, ~10 per class.

**Results (testing, as remembered):** 100% except `punch_downward` recall and `punch_center`
precision at 95% — a single downward window classified as center. The test set is small and
settings were chosen by test score, so expect lower accuracy on new sessions.
