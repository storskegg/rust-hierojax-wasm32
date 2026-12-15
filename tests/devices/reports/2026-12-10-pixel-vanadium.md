# Vanadium (Chromium) on GrapheneOS, Pixel — 2026-12-10

DJE-77. The card asked for Chrome, but the Pixel runs GrapheneOS and has no Chrome. Its browser is
Vanadium (`app.vanadium.browser`), Chromium-based, so the run used Vanadium (a maintainer's decision).

- **Browser:** Vanadium 159.0.8154.58.0 (versionCode 815405804), "Chrome/159" in its DevTools version.
  It reports "Chrome/159.0.0.0" and "Android 10; K" in its user agent (reduced UA).
- **Device:** Pixel (64220DLCQ0011Y), main profile (`--user 0`), over USB adb. 8 cores, devicePixelRatio
  2.55, screen 424×943 CSS px.
- **Harness:** `tests/devices` at 298622f, run by hand rather than `run.mjs android`, because that
  script opens `com.android.chrome` only:
  `node tests/devices/server.mjs`, `adb reverse tcp:8765 tcp:8765`, then
  `am start --user 0 -a android.intent.action.VIEW -d 'http://localhost:8765/run.html?label=pixel-vanadium&id=…' app.vanadium.browser`.
  Default query (`n=2500`, `reps=5`).
- **Afterwards:** the one harness tab was closed through the DevTools socket (`/json/close`), and no
  other tab was touched. The reverse and forward were removed, and nothing was installed or changed.

## Result: all checks pass

| Check | Result |
|---|---|
| Compat parity (2,500 fragments vs upstream) | 2500 / 2500 identical, max box difference 0, no differing fields |
| Compat engine detected | `blink` |
| Consistent golden (all 19,756) | all `2f6cec8bf973a3e1` ✓, determinism digest `2aaa73e7d4f0260f` ✓, 0 differ (142 s) |
| Paths output (5 blocks) | all render with path elements and a box; no console or uncaught errors |
| Errors in the run | none |
| Run time | 195 s |

Speed (300 clean fragments, 5 interleaved rounds, median and range, ms). Read the ratios, not the
times:

| upstream | compat | consistent |
|---|---|---|
| 1227.1 (1214.1–1243.4) | 1014.8 (1003.7–1044.1) | 710.7 (696.9–727.1) |

Compat is 0.83× upstream's time and consistent 0.58×.

The raw result is `2026-12-10-pixel-vanadium.json`, beside this file.
