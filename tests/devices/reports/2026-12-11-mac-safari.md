# Safari on the Mac — 2026-12-11

This is DJE-74.

- **Browser:** Safari 27.2 (22625.2.8.11.9), driven by `safaridriver` in its own automation window,
  with none of the user's Safari windows touched. The user turned on remote automation for this run.
- **Machine:** the Mac, Apple silicon. Safari reports "Intel Mac OS X 10_15_7", its frozen user agent.
  devicePixelRatio is 2.
- **Harness:** `node tests/devices/run.mjs safari --label mac-safari`, with the default query (`n=2500`,
  `reps=5`).

## Result: all checks pass

| Check | Result |
|---|---|
| Compat parity (2,500 fragments vs upstream) | 2500 / 2500 identical, max box difference 0, no differing fields |
| Compat engine detected | `webkit` |
| Consistent golden (all 19,756) | all `2f6cec8bf973a3e1` ✓, determinism digest `2aaa73e7d4f0260f` ✓, 0 differ |
| Paths output (5 blocks) | all render with path elements and a box; no console or uncaught errors |
| Errors in the run | none |
| Run time | 22 s |

Speed: 300 clean fragments, 5 interleaved rounds, median and range in ms. Read the ratios, not the
times:

| upstream | compat | consistent |
|---|---|---|
| 345 (335–348) | 243 (240–251) | 64 (62–85) |

Compat takes 0.70× upstream's time and consistent 0.19×.

The raw result is `2026-12-11-mac-safari.json`, beside this file.
