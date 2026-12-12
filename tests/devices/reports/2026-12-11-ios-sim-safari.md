# Mobile Safari in the iOS Simulator — 2026-12-11

This is DJE-75.

- **Browser:** Mobile Safari 27.2, in the iPhone 18 Pro simulator (iOS 27.2 runtime, 24B8117). Safari
  reports "iPhone OS 18_7" in its frozen user agent. devicePixelRatio is 3.
- **Simulator:** it was booted for this run, since no other session was using one, and shut down
  afterwards.
- **Harness:** `node tests/devices/run.mjs ios --device 5803BB2C-… --label ios-sim-safari`, with the
  default query (`n=2500`, `reps=5`).

## Result: all checks pass

| Check | Result |
|---|---|
| Compat parity (2,500 fragments vs upstream) | 2500 / 2500 identical, max box difference 0, no differing fields |
| Compat engine detected | `webkit` |
| Consistent golden (all 19,756) | all `2f6cec8bf973a3e1` ✓, determinism digest `2aaa73e7d4f0260f` ✓, 0 differ |
| Paths output (5 blocks) | all render with path elements and a box; no console or uncaught errors |
| Errors in the run | none |
| Run time | 27 s |

Speed: 300 clean fragments, 5 interleaved rounds, median and range in ms. The simulator runs on the
Mac's cores, so read the ratios, not the times:

| upstream | compat | consistent |
|---|---|---|
| 511 (498–545) | 436 (422–447) | 74 (73–91) |

Compat takes 0.85× upstream's time and consistent 0.14×.

The raw result is `2026-12-11-ios-sim-safari.json`, beside this file.
