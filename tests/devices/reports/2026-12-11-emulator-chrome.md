# Chrome in the Android emulator — 2026-12-11

This is DJE-76.

- **Browser:** Chrome 113.0.5672.136, the version that ships in the AVD image. Nothing was installed or
  updated.
- **Emulator:** `Pixel_7_Pro_API_34` (Android 14, arm64), serial emulator-5554, under the shared-device lock.
  It was booted with `-no-snapshot-save` and shut down afterwards. It reports devicePixelRatio 3.5.
- **First run:** Chrome's terms were accepted with "Use without an account", on the user's OK for this
  AVD only. There's no Google account on the device, usage and crash reporting are off, and the
  notifications prompt was declined.
- **Harness:** `node tests/devices/run.mjs android --serial emulator-5554 --no-lock --label emulator-chrome`
  (the lock was held by hand). It ran the default query, `n=2500` and `reps=5`.

## Result: all checks pass

| Check | Result |
|---|---|
| Compat parity (2,500 fragments vs upstream) | 2500 / 2500 identical, max box difference 0, no differing fields |
| Compat engine detected | `blink` |
| Consistent golden (all 19,756) | all `2f6cec8bf973a3e1` ✓, determinism digest `2aaa73e7d4f0260f` ✓, 0 differ |
| Paths output (5 blocks) | all render with path elements and a box; no console or uncaught errors |
| Errors in the run | none |
| Run time | 31 s |

Speed: 300 clean fragments, 5 interleaved rounds, median and range in ms. The emulator runs on
the Mac's cores, so read the ratios, not the times.

| upstream | compat | consistent |
|---|---|---|
| 532.2 (524.7–567.0) | 237.4 (223.8–272.2) | 131.4 (115.3–144.0) |

Compat takes 0.45× upstream's time and consistent 0.25×.

The raw result is `2026-12-11-emulator-chrome.json`, beside this file.
