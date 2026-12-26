# Tests

Everything here needs Node 24. The browser tests use Playwright 1.66.0 (pinned in
`parity/package.json`) with the browsers it caches in `~/Library/Caches/ms-playwright`;
nothing downloads browsers for you locally (`PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 npm ci`).
`docs/` and `src/` are upstream's and are only ever read.

Every script here that builds cleans first (`cargo clean`, and its own output folder), so a build starts from nothing.
Run `cargo clean` by hand before a direct `cargo build` or `cargo test`.

## Parity harness: `tests/parity/`

Runs a script (upstream's `docs/hierojax.js`, or any drop-in) over a fixed corpus in a real
browser and records what it produced; `compare.mjs` then says whether two runs agree.

```sh
cd tests/parity
npm ci
npm test                          # canonicalizer and allowlist tests, in all three engines

node corpus/build.mjs             # writes corpus/corpus.json (git-ignored), ~19.8k fragments
node corpus/build.mjs --check     # rebuild and compare with the committed corpus/manifest.json
node corpus/build.mjs --update    # after an intended change, rewrite the manifest

node run.mjs --engine chromium --run-id A
node run.mjs --engine firefox  --run-id S --shuffle 1
node run.mjs --engine firefox  --run-id H --prefs '{"privacy.resistFingerprinting":true}'
node run.mjs --engine webkit   --impl ../../build/compat --run-id wasm     # a replacement
node run.mjs --engine webkit   --impl ../../build/compat --config '{"svgScalable":true}'   # with site options
node compare.mjs out/upstream-chromium-A.json.gz out/<other>.json.gz       # exit 1 on a difference

node selfcheck.mjs [--engines chromium,firefox] [--hardened] [--no-run]    # the gate, below
```

`npm test` is `node --test "test/*.test.mjs"`. Four of its files (`config`, `datatext`, `depth`, `engine`) test the
compat build and skip their tests when `build/compat` is missing, and `config`'s `syntax.parse` test also when
`build/embedded` is missing; a skipped test does not fail the run. So build both first
(`node ../../tools/build-compat.mjs`, `node ../../tools/build-compat.mjs --embed --out ../../build/embedded`).
`node --test` runs the files in parallel, so several browsers are open at once;
`node --test --test-concurrency=1 "test/*.test.mjs"` runs one file at a time.

- **Corpus.** Fragments come with their real `data-*` attributes and the computed font size
  and colour of their context: `demo.html`, `testsuite.html` (its `<hierojax-demo>` elements
  expanded by upstream's own script into the 10 variants each), `interactive.html`'s defaults,
  every `docs/texts/*.html`, the site's two lines, every sign in the font, rotations and
  mirror on a sample, every entry of `Shapes.insertions`, `.ligatures` and `.rotations`, each
  variation selector, an options matrix (pairwise plus one factor at a time), three font
  sizes (22, 40 and 33.6), and 5,000 fragments generated from `src/syntax.jison` (fixed
  seed, kept only if upstream's parser accepts them). The class of a fragment (plain,
  insertion, enclosure, overlay, bracket, options) and its group are in each item;
  `corpus/manifest.json` records the count and a hash per group.
- **Run.** `--impl upstream` (default) serves `docs/hierojax.js`. `--impl <dir>` serves
  `<dir>/hierojax.js` in its place (and any other file in `<dir>`, such as a `.wasm`), and
  `--impl <file.js>` a single script. The page template (`/parity.html`), stylesheet and font
  are always `docs/`'s. Fragments run in batches of 200, each batch in a fresh browser context
  (so upstream's global measurement memo starts empty per batch); a batch that crashes is
  retried, then run fragment by fragment. `--ready 'expr'` replaces the font-ready test
  (`hierojax.nFontsLoaded == hierojax.nFonts`) if a replacement exposes something else.
  Per fragment it records: the canonical output (`html`), each canvas's size and a pixel hash
  (`getImageData`), bounding boxes, `console` output (parse errors are `console.log`),
  `alert`s, any exception, the text a selection of the element gives, and its `textContent`.
  Results go to `out/<impl>-<engine>-<run id>.json.gz`.
- **Canonicalizer** (`lib/canon.mjs`). Runs in the page, in the engine that produced the DOM:
  attributes sorted, `style` read back through the CSSOM, adjacent text nodes merged, one node
  per line. Firefox serializes attributes in a different order, so raw `outerHTML` is not
  comparable.
- **Compare.** Per class and per group: identical share, largest numeric difference, which
  fields differ, and a readable diff of the first few. Exit 1 unless every difference is on
  `allowlist.json` (a list of `{id | group | class, engine?, fields?, reason}`; `reason` is
  required; it starts empty).
- **Gate: `selfcheck.mjs`.** Upstream against upstream: two fresh runs in corpus order must show
  0 differences in each engine. A third run in a seeded shuffled order is compared and
  reported but not gated: upstream's memo keeps the first value for a key rounded to two
  decimals, so output can depend on order. `--hardened` adds Firefox with
  `privacy.resistFingerprinting=true`, compared with itself and with normal Firefox, recorded
  and not gated. Full run: about 3 to 4 minutes per engine on an M-series Mac, and the whole thing with
`--hardened` takes about 15.
- **Gate for the port (the compat build).** `node ../../tools/build-compat.mjs` builds
  `build/compat/` (the wasm and its shim); then run it as above with `--impl ../../build/compat`
  and compare, with the one ruling in the plan about text (the port's parse error message
  differs from jison's):

  ```sh
  node run.mjs --engine chromium                                  --run-id A
  node run.mjs --engine chromium --impl ../../build/compat        --run-id W
  node compare.mjs out/upstream-chromium-A.json.gz out/compat-chromium-W.json.gz --ignore-parse-error-text
  ```

  Nothing is unsupported any more (canvas, DOM and every option are ported), so there is no
  `--covered-only` in the gate: every one of the 19,756 fragments is compared, including each
  canvas's pixels, with the allowlist below. `--ignore-parse-error-text` leaves out what follows
  `Error: ` in a logged parse error; everything else in it, the fragment's text included, is
  compared. A fragment the port still declines (a `data-sep` so large that upstream would never
  finish) comes back with `unsupported: <reason>`; there is none in the corpus.
- **Shuffled, port against upstream.** Upstream's output depends on the order (its memo), so the
  same seed must give the same output in both: `--shuffle 7` on both sides, full corpus, no
  `--covered-by`.
- **Allowlist.** One entry, group `depth`: the parser's limit of 256 levels of nesting. Upstream
  lays out 257 and 1,000 levels of enclosures (slowly) and overflows its own stack in `toString`
  at a few thousand (in Chromium; Firefox and WebKit have deeper stacks); the port gives a parse
  error. No real text nests that deep. `test/depth.test.mjs` pins what each side does at 256,
  257, 1,000 and 3,000 in every engine, and the group is in the stress corpus.
- **Stress corpus.** `node corpus/stress.mjs` writes `out/stress.json`: fragments that use group
  pixels under options outside any sensible range (negative `data-sep`, font sizes 0, NaN and
  negative, an unknown `data-dir`), in all three types and with odd colours (a semicolon, a
  comment, `!important`), every overlay ligature with its insertion places, empty enclosures
  everywhere, deep nesting, very wide canvases, and the `depth` group. Upstream's own code throws
  `RangeError`s and `TypeError`s here. Run both with `--corpus out/stress.json`, then compare as
  usual, also with `--corpus out/stress.json` (without it the groups are unknown and the `depth`
  entry of the allowlist does not match). Not in the manifest.
- **Real pages: `realpages.mjs`.** Every page of `docs/` that loads `hierojax.js`, as it stands,
  once with upstream and once with the replacement swapped in through the server. The test calls
  nothing: the page does what it does at `DOMContentLoaded`, in the order and state of a real
  load. When the page has been quiet for 1.5 s the whole document is compared: canonical DOM, the
  pixels of every canvas, the bounding boxes of the fragments, the visible text, console, alerts
  and exceptions. `interactive.html` is also driven as a visitor does it: each type with two
  directions, with the colours and the hatching changed. Pages that use internals (`Shapes.*`,
  `Group.*`: `insertionlist`, `ligaturelist`, `rotationlist`, `rotationliststandard`) are listed as
  out of scope, with the reason. `testsuite.html` calls `syntax.parse` at `DOMContentLoaded`, so it
  is run with the build that has the module inside the script (`--embedded`); with the default
  build it fails by design (`js/compat/README.md`). The boxes of the fragments are compared as the
  page left them (that is what a visitor sees) and again after a fresh layout of the same DOM.
  Both must be equal, in every engine, with no `--fresh-layout`. In WebKit upstream's incremental
  one-fragment-at-a-time writes leave boxes that a fresh layout does not give, on a page with a
  `type=dom` fragment, and the shim reproduces them by forcing a layout around each such fragment
  (`js/compat/README.md`), so these pages are exact. Because `testsuite.html`, `pagecheck`, `batchedge`
  and the corpus page have `type=dom` fragments, they are also run with the lever `forcebatch`
  (`--levers batch,fontwait,forcebatch`, the test build, below), which leaves that out: there the boxes as
  left differ in WebKit (`--fresh-layout` or `--ignore-boxes` leaves them out; 947 of 959 on the test suite)
  and nothing else may. `batchedge` has a page of its own for the trigger, whose boxes it compares in both runs.

  ```sh
  node ../../tools/build-compat.mjs --embed --out ../../build/embedded
  node realpages.mjs --impl ../../build/compat --embedded ../../build/embedded [--pages demo.html,...]
  node realpages.mjs --impl ../../build/compat --corpus-page     # the corpus in one page, one processFragments()
  ```

  `--corpus-page` puts every corpus fragment that upstream lays out without throwing in one
  document, in corpus order, and calls `hierojax.processFragments()` once, which is the call that
  batches (the per-fragment harness calls `processFragmentNow`, which does not). It compares each
  fragment's canonical DOM, canvas pixels and box, and the log.
- **Site options.** The compat build with the site's options (`HIEROJAX_CONFIG`: `fontUrl`,
  `fontFormat`, `svgScalable`, `autoProcess`) against the site's own patched `src/hierojax.js`,
  read from that repository when the test runs (it is not copied here):

  ```sh
  SITE=/path/to/the/site/src/hierojax.js
  CFG='{"fontUrl":"/NewGardiner.woff2","fontFormat":"woff2","svgScalable":true,"autoProcess":true}'
  node run.mjs --engine chromium --impl $SITE --run-id site --config "$CFG" --out out/site-chromium.json.gz
  node run.mjs --engine chromium --impl ../../build/compat --run-id site --config "$CFG" --out out/compat-site-chromium.json.gz
  node compare.mjs out/site-chromium.json.gz out/compat-site-chromium.json.gz --ignore-parse-error-text
  node realpages.mjs --impl ../../build/compat --embedded ../../build/embedded --site $SITE
  ```

  (`--config` is given to both runs; the site's script ignores it. The server answers
  `/NewGardiner.woff2` with the bytes of `docs/NewGardiner.otf` for both.)
- **Linux.** `.github/workflows/parity.yml` is `workflow_dispatch` only. Every run compares the corpus it builds
  with `corpus/manifest.json` (`build.mjs --check`) and, if that fails, carries on and fails at the end. Its `impl` input is
  `upstream` (the baseline for a platform comparison), `compat` or `both`. With `both` it builds the
  compat drop-in, runs both in the chosen engines (run id `linux`), compares them with
  `compare.mjs --ignore-parse-error-text`, runs `realpages.mjs` (pages, and the corpus page),
  `pagecheck.mjs` and `batchedge.mjs`, and fails on a difference. The artifact (kept for 7 days)
  holds `out/*.json.gz`. After downloading it into `linux/`:
  `node compare.mjs --mode linux-vs-mac out/ linux/ --a-run A --b-run linux`
  (a report; it never fails).

## Consistent mode: `tests/golden/`

Reference files of consistent mode, compared byte for byte in each engine and natively, and the
drift against upstream: see `tests/golden/README.md`.

## Parser: `tests/parser/`

The port's parser against upstream's jison parser (`src/syntax.js` with `src/formatting.js`, loaded unmodified in
a `vm` context by `oracle.mjs`). Native and Node, no browser.

```sh
node tests/parser/run.mjs [--no-gen] [--no-build]       # the differential test
cargo test -p hieroxide-core --test parser_fixtures     # a sample of it, no Node
node tests/parser/mkfixtures.mjs                        # after a full run: rewrite fixtures.txt
node tests/parser/gen.mjs && cargo run --release -p hieroxide-core --example parser_bench   # parse throughput
```

- `run.mjs` generates the inputs into `tests/parser/out/` (git-ignored; `gen.mjs`, deterministic) in five
  classes: fragments of `docs/`, random strings over the token alphabet, mutations, sentences derived from
  `src/syntax.jison`, and hand-picked edge cases. It builds `examples/parser_dump` (after `cargo clean`), runs the
  oracle and the Rust parser over each class and compares accept or reject, `toString` and a dump of the tree,
  line by line. It prints totals by class and the coverage of the grammar's productions by the derived inputs,
  and exits non-zero on any difference or a production never hit. `--no-gen` and `--no-build` skip those steps.
- `fixtures.rs` (`parser_fixtures`, a `[[test]]` of `hieroxide-core`, so also part of `cargo test --workspace`)
  checks the parser against `fixtures.txt`: a sample of short cases from every class, with the oracle's answer.
  `mkfixtures.mjs` writes it from `out/` of a finished run.

## Nesting depth: `tests/stack/` and `tools/stack-probe.mjs`

The parser allows 256 levels of nesting (the `depth` group of the allowlist above). Whether the wasm build copes
is checked in two halves:

```sh
node tests/stack/browsers.mjs [--impl build/compat] [--engines chromium,firefox,webkit]
node tools/stack-probe.mjs [--depth 256] [--shape vertical|insertion|enclosure|delimited|mixed|insvert|inshor|enclinsvert] [--step 256]
```

- `browsers.mjs`: the engines' own call stacks. Fragments of 64, 128, 192, 256 and 257 levels through the parity
  harness's page with `build/compat` (the default `--impl`); up to 256 each must give an `svg`, 257 a parse error.
  Exit 1 otherwise. Needs `build/compat` and the `tests/parity` install.
- `stack-probe.mjs`: the module's shadow stack (its own 1 MiB in linear memory). It runs the module in Node with a
  stand-in canvas host, lowers the initial `__stack_pointer` in the binary and bisects to the least size at which
  the fragment still lays out: the peak use, to `--step` bytes. A measurement, not a gate. It reads
  `build/compat/hieroxide_wasm_bg.wasm` and `target/compat-bindgen/hieroxide_wasm.js` (`--module`, `--glue`), so
  run it after `node tools/build-compat.mjs`, and needs `wasm-tools` on `PATH` (not a dependency).

## Browsers Playwright cannot drive: `tests/devices/`

A server (`server.mjs`) serves a page that runs the checks itself and posts one JSON result back: compat parity on a
sample of the corpus, consistent mode's golden hashes, path output, a rough speed comparison and the environment.
See `tests/devices/README.md`.

```sh
node tests/devices/playwright.mjs [--engines chromium,firefox,webkit]   # the harness itself, in Playwright's engines
node tests/devices/run.mjs safari|ios|android [--serial SERIAL]        # needs a device or simulator
node tests/devices/report.mjs [--details]                              # the runs in tests/devices/out/ as a table
```

`playwright.mjs` needs no device: there the answers are known and every check must pass. It needs the
`tests/parity` install, the corpus and the builds the README lists. Desktop Safari, the iOS Simulator, the Android
emulator and a real phone each need that device and its setup (`tests/devices/README.md`, Running on the targets);
the reports of past runs are in `tests/devices/reports/`.

## Path blocks, the API and the command line

Native, no browser (the corpus is the golden one, 19,756 fragments, 19,636 of which parse):

```sh
cargo test -p hieroxide      # api.rs, corpus.rs, outlines.rs; about 30 s
cargo test -p hieroxide-cli      # cli.rs: golden bytes, batch mode, errors; with the unit tests of the JSON reader
```

- `tests/api/corpus.rs`. The text printer through the API is `tests/golden/hashes.txt.gz`, all 19,756. For
  each fragment, in each way of carrying the copyable text, the path block places every sign by the numbers of the
  text block (read from the two markups: the `x`, `y`, `font-size` and `transform` of the text, and the
  `transform` chain of the path: 195,614 signs), with the same `width`, `height` and `viewBox`; what a selection
  copies and `data-text` are the source, character for character (this includes the 1,054 fragments whose
  enclosure ends the tree writes otherwise); no block has an `id`, `defs`, `use`, `url(`, `href`, `style`
  element, script, image or `class`; output in a shuffled order is the same bytes.
- `tests/api/outlines.rs`. The path data of every glyph of the font (1,120) read back, by a reader of the
  path grammar written for the test, is the outline to a tenth of a unit. It found a real bug (an absolute
  `M` makes the implied linetos absolute).
- `tests/api/api.rs`. Errors are values: bad fonts (prefixes and bit flips of the real one), bad text with its
  position, numbers that cannot be used. The data: `glyphs()` puts the outline's box where layout put the sign
  (4,182 signs; at most 0.105 em off, 19 further than 0.02 em), roles, mirroring, units, `Send`.
- `tests/cli/cli.rs` and `tests/cli/golden/`. Golden bytes of sixteen blocks (each also from stdin, and a second
  run; five of them `--contents`), the environment variable, batch mode (golden `batch.out`: ids, a parse error,
  option errors, bad JSON, an empty line, an escaped label), the exit status and message of every error. A change of
  output is a versioned change: `HIEROXIDE_CLI_UPDATE=1 cargo test -p hieroxide-cli --test cli`.
  `tests/cli/vd.rs` (`cargo test -p hieroxide-cli --test vd`, golden `*.xml`): the Android vector drawable, `--kind vd`. The
  root, the groups of a flip, a rotation and a mirrored rotation, the path data and the points (both drawings put through
  their transforms) against the path SVG's, colours, shading, the errors, the options that are ignored, batch mode, bytes.
  `hieroxide fill` (golden `fill.html`): a page with a comment, `script`, `style`, `textarea` and `title` that hold
  spans, a quoted `>` in attributes, CRLF and tabs, and three spans (one with character references and `data-*`
  options, one with white space around its text, one separated) comes out as the input with exactly the contents of
  the three spans replaced, byte for byte; a second run gives the same bytes; options of the span win over the command
  line's and `type` and `standalone` are ignored; `-o`, `-` and in-place; every error (a fragment that does not parse,
  an unknown named reference, a comment, tag, quote, `script` or span never closed, a self-closing span, an end tag
  that does not match, a span in a span, a file that is not UTF-8, markup with no `data-text`, a second run after
  `--no-data-text`) names its line, writes nothing and exits 1; all the failing spans are named. The scanner's own
  unit tests are in `crates/hieroxide-cli/src/fill.rs` (`cargo test -p hieroxide-cli --bin hieroxide`).

In the browsers (`tests/paths/`; needs `cargo build --release -p hieroxide-cli` and the `tests/parity` install;
`wasm.mjs` also `build/consistent` and `build/consistent-paths` (`node tools/build-consistent.mjs --only consistent`, then
`--only consistent-paths`), and `rescript.mjs` `build/compat`, `build/consistent-bench` (`node tests/bench/make-consistent.mjs`)
and `build/consistent-paths`; the others read no build):

```sh
node tests/paths/page.mjs        # a page with no script, no font, no stylesheet and the CSP header: 1,020 blocks
node tests/paths/pixels.mjs      # path blocks against consistent mode's text blocks, as pixels
node tests/paths/selection.mjs   # selecting and copying, against the source; screenshots in tests/paths/out/selection
node tests/paths/wasm.mjs        # the browser module against the CLI, byte for byte (needs both builds)
node tests/paths/bytes.mjs       # bytes per block, raw, gzip and brotli
node tests/paths/host.mjs        # contents blocks inside a span with the page's own CSS, in eight shapes of page
node tests/paths/gestures.mjs    # the mouse on a block (double and triple click, drags, select-all) against upstream's script, and the selected look
node tests/paths/minfont.mjs     # the same blocks with a minimum font size forced (12 px) and with text autosizing: copy exact, no page overflow
node tests/paths/rescript.mjs    # what hierojax's scripts do to a filled page (needs build/compat, consistent-bench, consistent-paths)
```

- `page.mjs`. No CSP violation (Playwright adds a listener for `securitypolicyviolation`, which the policy does not
  bar; a control page that does break it shows the listener sees one), no console message, no failed request, no
  request but the page's own, no element with an `id`, no reference or script or style in any block, a named
  `role="img"` for each `data-text`, every `svg` the size in em that it says, and the block on the line where the text
  block is (its bottom 0.1 em below the baseline), as one `svg` and as its wrapper.
- `pixels.mjs`. A font is drawn by the engine with its own anti-aliasing, hinting and (on a Mac) smoothing, so
  path and text cannot be the same pixels. The measure is of where the ink is: a *mark* is a pixel with ink above 0.25;
  the *mismatch* of a pair is the marks of either block that have no mark of the other within 1 CSS px, over all
  marks of both, at a device scale of 2 and 60 px text. Anti-aliasing and hinting move an edge by under a pixel, a
  sign in the wrong place or a missing stroke does not. A pair fails above 0.08, or when the path's ink is under 0.7 or
  over 1.25 of the text's. The measured worst of 300 pairs (every class, `hrl`, `vlr`, separated, border, both
  shadings, rotations and mirror) is 0.032, and the median ink of a path block is 0.88 of the text's
  (smoothing thickens text), so the limit is 2.5 times the worst. The worst pair of each class, side by side, is
  in `tests/paths/out/pixels`.
- `selection.mjs`. Per engine, fixture and kind: the text a selection of the block gives, of its paragraph, what the
  real clipboard pastes into a textarea (only with `--clipboard`, which replaces your clipboard; otherwise skipped, and the output says so), and what a mouse drag from a sign near the
  start to one near the end selects (the drag is made where a line has six signs of room to drag across; the 19,000 px wall is not dragged). Exact for the overlay everywhere (exit 1 otherwise), for a column, `hrl`, rotated and mirrored signs, format controls and variation selectors too; reported for the other
  kind. Playwright's WebKit does not paint a selection in screenshots, whatever the page (a plain paragraph
  too), so its highlight cannot be shown: the ranges are real.
- `wasm.mjs`. 610 fragments of the corpus: the module's path and text markup is the CLI's, byte for byte, in
  each engine; so is `contents: true`, and `render` of it into an element leaves the element's class and attributes
  alone; the default build's `svg: 'paths'` is the error `unsupported`; errors have kinds and positions.
- `host.mjs`. The `--contents` block in a `<span class="hierojax" data-type="svg" data-standalone="true">` under the
  page's own CSS: upstream's `docs/hierojax.css` (`upstream`, and with `svg { display: block }`), no CSS at all
  (`no-css`), a fixed box that centres the svg (`display: inline-flex; justify-content: center; align-items: center;
  contain: layout; width; height` with `svg { display: block; flex: none }`) bigger than, smaller than and as big as
  the svg, and `dir="rtl"` with the upstream rules and with the box; each with a line, a column (`vlr`), `hrl`, a
  font size of the block's own, and (where the span has no box) a separated line; 34 pages per engine, with the
  CSP header, and a control page without the generic `font-family`, which asks for the font. Per page: nothing
  between the span and the svg (its children are the text and the svg: zero elements between; separated: the one
  classless layout span); the span's class and attributes are as written; the svg is its em at its font size; the
  box of the invisible text against the svg's (px) and, for a line of signs (a run of text, below), the run's signs in order and the last ending where the svg ends (to a tenth of an em), for a column the box over the ink of each sign; the text a
  selection of the span, of its paragraph, and a mouse drag gives, against the source (never the clipboard); no CSP
  violation, no console message, and no request for the font that the invisible text did not already cause (a
  page that names the font for an element with an inline svg asks for it by itself, for the line's strut: the page
  without the text is the baseline); and the page with the same block and no invisible text (`selectable: none`)
  has the same boxes, to 0.01 px, for the span, the svg, the paragraph and the text after it. Exit 1 on a failure;
  the numbers are in `tests/paths/out/host/results.json`, a picture of each line per engine beside it.
  What it found: the text lands on the svg to 0.02 px (across, and in size) in every page, and down in every page
  where the svg is a block or a flex item (the site's shape, and any `svg { display: block }`). Where the svg is an
  inline box in a line (`upstream`, `no-css`, `rtl`), the static position of the text is the top of the *line*, which is
  above the svg's top when the line is taller above the baseline than the svg is: 5.2 px for a 1.07 em svg in
  40 px text with the font named (the font's strut), 15.9 px for the same svg at 30 px, 8.9 px (Chromium, WebKit) or
  5.9 px (Firefox) with no CSS and the 30 px svg, and 0 when the svg is taller than the line's strut. Copying is exact
  there; only the highlight and the drag's boxes sit too high. The report says so and does not gate it (`inlineSvg` in
  the file). Firefox puts a line break where a selection takes in a block-level svg (`svg { display: block }`) whether
  or not the page has our text (the page without it shows the same), so there a trailing break is accepted when the
  page alone gives one. Upstream's own output in Firefox has no such break, and in WebKit it has one that ours has not.

### The mouse on a block: `gestures.mjs`

The invisible text of a line of signs (`hlr`, `hrl`) is one run of text in a tiny font (`font-size: .01em`, a hundredth of the
block's), one `span` per sign whose `letter-spacing` is the sign's room on the line (the natural advance of a glyph, about
one em of that font, is taken off), in a flat box the size of the svg with a `line-height` as tall as it, in
`direction: ltr` (or `rtl` with `unicode-bidi: bidi-override` for `hrl`); signs that overlap (a stack) share their
column's width. The browser sees one line of text, as it does upstream's. The svg is `user-select: none`. A column
(`vlr`, `vrl`) and anything whose signs do not run along one line keep a box per sign. The tiny font is what hides a
painted selection of the text: of the inline styles tried (Chromium and Firefox), only a tiny font size, `font-size-adjust`
and `opacity` (which hides the highlight too) hid the glyph the engine paints; `-webkit-text-fill-color`, `clip-path`,
`mix-blend-mode`, `color-scheme` and `filter` did not (`mix-blend-mode: multiply` keeps the ink dark under the highlight, and
makes the highlight vanish on a dark page, so it is not used). Positions are within 0.05 em of the drawing in the three engines.

`gestures.mjs` drives the mouse (`page.mouse`, `clickCount` for double and triple clicks; never the clipboard) on pages with a
paragraph above the block, the block alone or between `before` and `after`, in five shapes (upstream's CSS, no CSS, the
fixed centring box, `dir="rtl"`), for lines of 8, 16 and 33 signs and `hrl`, with upstream's script (the baseline: its svg
text) and with the path block, and reports what `getSelection().toString()` gives against the source per gesture (the head of
the file has the columns). Then it photographs the selected state and counts stray ink (dark pixels that the unselected picture
does not have, and holes in the highlight) and measures the highlight. It gates what is reliable in all three headless engines:
select-all is exactly the source; a triple click takes the whole block; a double click does in Chromium and Firefox; a drag
across part of a line and one from the first sign to the last give a contiguous part of the source (not in WebKit across the
8-sign line); stray ink is under 1.5% in Chromium and Firefox, and there is a highlight. The rest is reported beside upstream's
column. `--site DIR` runs the same on `DIR/ref.html` and `DIR/filled.html` (a real page, as a one-off check). Pictures of every
selected state go to `tests/paths/out/gestures`. Playwright's WebKit paints no selection in a screenshot, headless or headed, so
nothing about WebKit's highlight or stray ink can be said from here.

Measured (Playwright 1.65.0, macOS; the headed run gave the same cells): the 33-sign line with a paragraph above and the block alone
under upstream's CSS. "up" is upstream's script, "path" is ours; `W4 N1` is five clicks, four taking the whole block and one nothing.

| | Chromium up / path | Firefox up / path | WebKit up / path |
|---|---|---|---|
| click | nothing / nothing | nothing / nothing | nothing / nothing |
| double click | W4 N1 / W5 | W5 / W5 | partial words (W0 P4 N1) / mostly nothing (W0 P1 N4) |
| triple click | W5 / W5 | W5 / W5 | W5 / W5 |
| drag from beside the line (either margin) | whole / whole | 25 of 33 / nothing | whole / whole |
| first sign to last | 29 of 33 / 28 | 29 / 29 | 29 / 30 |
| across part (a quarter to three quarters) | nothing / 14 of the 16 between | 15 / 15 | 15 / 14 or 23 |
| from the paragraph above to the end | above text and whole / the same | the same | the same |
| select-all | exact | exact | exact |
| highlight | one band the svg's size; the ink under it is lightened / the same | opaque blue behind the signs, hiding the ink / a line 3 px tall | not painted |

**A minimum font size.** A browser can be told never to draw text under N px. `minfont.mjs` sets 12 px in Chromium
(`--blink-settings=minimumFontSize=12,minimumLogicalFontSize=12`) and Firefox (`font.minimum-size.*` for each language group); WebKit
has no such setting in Playwright. In both, the glyph of the run is then 14 px (Chromium) or 20 px (Firefox), not 0.4 px:
copy is still exact (the block, its paragraph, select-all), the box of the run is still the svg's size, and the run itself is
longer than the block (882 px of text for a 525 px block; the natural advance of each glyph is no longer the speck the
spacing allowed for). With the run clipped to the box (`overflow: hidden; overflow: clip`), the page's `scrollWidth` is the
same as for the same block with no invisible text, for a short line at the right edge of a 400 px page and for a long one in all
three shapes but one (below). What does not hold: the ghost is back (stray ink 3.6 to 5%
in Chromium; in Firefox the glyph is white on the opaque highlight, which the dark-pixel count does not see; both are in the
pictures in `tests/paths/out/minfont`), the highlight is taller (Firefox 21 px), and the signs after the first third of a long line sit
further right than the drawing, so a drag to the last sign of 33 reaches the 19th (clicks, double and triple clicks, drags from
beside the line and drags across part still give whole blocks and contiguous parts). That is a documented limit: a page that forces
a minimum size gets copy that is exact and a page that does not scroll, and a selection that shows glyphs. Nothing inline
fixes the glyph (`font-size: 0` would, since a minimum does not apply to it, but it also removes the highlight in both engines).
Letter-spacing in `cqw` rather than em does not help: the spacing was not scaled, the glyph's advance is. Chromium's text autosizing on a mobile
page (`textAutosizingEnabled`, no viewport meta tag) changed nothing in the run (glyph 0 px, box 525 by 43; whether it
inflated the page's own text there was not checked). One case adds overflow with no setting at all, and did with the box of
the previous overlay: in Firefox, with `text-align: right` and a line wider than the page (33 signs in a 400 px page), in a span with no
CSS, the static position of an absolutely positioned box is a page width to the right; `minfont.mjs` reports it as known.
Firefox also draws a 17 px box for each character of Unicode 15 or later that no font on the system has (U+1342F, U+13439 and
up, and the signs after U+13460), whatever the font size, so in the run they are in a font of size 0; the signs of Unicode 5.2 are
assumed to have a font (on a system with none, Firefox's positions would drift in every line; not tried).

Worse than upstream's script, per engine:

- Chromium: a drag from the right margin leftwards into the fixed centring box gets nothing (upstream 29 of 33); on the real site
  page (a flex block in a flex parent) a drag from either margin gets nothing (upstream: the whole line, and 6 of 8 for the title).
- Firefox: a drag from beside the line when the host is an inline block (nothing; upstream 25 of 33; with the `user-select: none` on the
  svg a flex or inline host gives the whole line, and the real site page does too); the highlight is a line 3 px tall, because
  Firefox's follows the font size, and a size that gives a better one (0.05 em: 4 px; 0.1 em: 6 px) also paints a visible
  glyph (1% and 2.8% stray ink) and moves the signs 0.2 and 0.4 em.
- WebKit: a double click (the engine takes a word only at a glyph, and the glyph is a speck: mostly nothing, where upstream's takes
  partial words), and a drag across part of the 8-sign line (nothing; upstream 4 of 8).
- A column (`vlr`, `vrl`) keeps the boxes of before, so its gestures and ghost are as they were: a double click takes one or two signs,
  and a glyph is painted when it is selected.

Every other cell of `tests/paths/out/gestures/results.json` is equal to upstream's or better.

### What a script does to a filled page

A page that keeps `class="hierojax"` and still loads a hierojax script gives the script spans that hold a block, not
text. Upstream's `processFragmentNow` reads `elem.innerText`, empties the element and parses what it read; the
consistent drop-in does the same. Compat does too, except that it reads the `data-text` of a descendant when there is
one (`readFragment`), so it redraws a filled block; upstream never writes `data-text`, so nothing upstream can receive
is read differently (`tests/parity/test/datatext.test.mjs` pins that a span with no `data-text` descendant gives
upstream's output, in all three engines). `rescript.mjs` runs each of them on a span filled
three ways (`--selectable` overlay, svg, none), against a baseline of a span with the source in it, in the three
engines, and prints what `innerText` was and what the span holds after. Measured (Playwright 1.65.0):

| Span filled with | `innerText` of the span | upstream | the drop-in stand-in | `render(el, el.innerText, ...)` of the module |
|---|---|---|---|---|
| overlay | the source, in all three (a line of signs is one run of text; before the run it had a line break between sign boxes in Chromium and Firefox) | redrawn, markup identical to a span that never had a block, in all three (before the run: the red "parse error; see log" in Chromium and Firefox) | redrawn, in all three (before: wiped in Chromium and Firefox) | the block is kept (errors are values: the element is left as it was); WebKit: the same bytes again |
| svg | the source, in all three | redrawn, markup identical to a span that never had a block | the same | the same |
| none | the empty string | the empty fragment parses: the block is replaced by a drawing of nothing, in all three | the same | the same |

The table is for upstream's script (compat redraws every kind in every engine, which `rescript.mjs` gates). Now that the
invisible text of a line of signs is one run, `innerText` of an overlay block is the source, and upstream's script redraws it
in all three engines (a column or a block of several lines keeps a box per sign and may still read line breaks). A `none` block is replaced by a drawing of nothing, silently, and an `svg` block survives because the text inside an `svg` is what
`innerText` reads. Upstream's script cannot be changed by us, and a filled page should not run it: the way to a correct page is the one
`fill` is for, no script on it. A page that must keep a script has two ways out: use compat, or read the text from
`data-text` and not from `innerText` (`render(el, el.dataset.text ?? el.querySelector('[data-text]').dataset.text, ...)`).
The guard cost 21 B of brotli in compat (71,727 to 71,748 B). `--compat DIR` runs the script with another build of it.

**Selection boxes where the svg is inline.** With `--contents` the invisible text sits at the static position the
svg takes, which is exact when the svg is a block or a flex item and too high by the line's excess when it is an inline
box in a taller line (`host.mjs`). A page with upstream's CSS (an inline-block `.hierojax`) can add
`.hierojax svg { display: block }` to get exact boxes. Do not use it on an inline host that has no `display` of its own
(a bare `<span class="hierojax">` in a paragraph): the svg then becomes a block inside an inline box and breaks the
line. The block rule is the page's choice; there is no second contents mode.

```sh
node tools/size-check.mjs --build --paths                                                                      # sizes, below
(cd tests/types && npm ci --ignore-scripts && npm test)                                                        # index.d.ts
```

`tests/types` compiles `types.test.ts` against `js/hieroxide/index.d.ts` (what the types promise and what they
refuse, with `@ts-expect-error`) and checks that the names the `.d.ts` declares are those `index.js` exports.

## Benchmarks: `tests/bench/`

```sh
cd tests/bench
node run.mjs --engine chromium            # prints, writes out/<engine>-<platform>.json
node run.mjs --engine firefox --record    # writes baselines/<engine>-mac-arm64.json
node run.mjs --engine webkit --impl <dir> # any implementation, same pages
```

Median of 5 fresh loads of `texts/PBM10474.html` and `testsuite.html`: script parse+eval,
font load, wait-to-start, `processFragmentsNow` total and its split (parse, format+fit,
print, other, canvas operations), counts, per-fragment p50/p95. Chromium also with a 4x CPU
throttle. Committed baselines are in `baselines/`. Timing is not in CI. It reuses
`tests/parity/lib` (so install there first).

### The test build, and the levers of the compat shim

The shipped `build/compat` has no switches: `processFragmentsNow` batches, the wait for the font is a promise,
the two scratch canvases are reused, and no variable or URL parameter changes any of it. The tests that need to
switch something run the **test build**, the same code plus the regions of `js/compat/hierojax.js` between its
`test-levers` markers (`tools/strip-test-levers.mjs` cuts them out of the shipped one, before the minifier reads
it), made beside the shipped one with a `-test` on its name:

```sh
node tools/build-compat.mjs                                                        # build/compat
node tools/build-compat.mjs --embed --out build/embedded
node tools/build-compat.mjs --test-levers                                          # build/compat-test
node tools/build-compat.mjs --embed --test-levers --out build/embedded-test
```

A test given `--levers` (`realpages`, `mixedpages`) or running its second pass (`pagecheck`, `batchedge`) takes
the test build that goes with `--impl` by itself (`tests/parity/lib/testbuild.mjs`), and stops if there is none,
so that a lever is never silently ignored. The levers (a comma-separated list; the default `batch,fontwait`):
`batch` (`processFragment(elem)` is unaffected), `fontwait` (the alert for a font that never loads comes after
the same 36.4 s), `forcebatch` (no layout is forced between writes in WebKit), `engine=blink|gecko|webkit`
(behave as that engine, to test the WebKit path in another one). The list comes from `window.HIEROXIDE_LEVERS`,
else the page URL's `?hx=...`, else `HIEROXIDE_LEVERS_DEFAULT`, which `variants.mjs` rewrites. The profile hooks
that `inject.js` uses (`hierojax.profile`, `lastTimings`) are in the test build too, so the stage splits of
`run.mjs` and `profile.mjs` need it (`--impl ../../build/compat-test`). The wasm side of the hooks (`set_profile`, `timings`) is the Cargo feature
`test-levers`, which `--test-levers` turns on; the shipped module does not export them.

```sh
node tests/bench/variants.mjs base= batch fontwait all=batch,fontwait   # build/variants/<name>/, from the test build
node tests/bench/make-control.mjs      # build/control/: docs/hierojax.js + the same batching, patched at build time
node run.mjs --engine chromium --covered --impl ../../build/control     # also: --real, the big page
node table.mjs label=out/file.json ...                                  # the rows of a comparison
node profile.mjs --impl ../../build/compat-test                         # Chromium: CPU profile and trace events
node batchedge.mjs --impl ../../build/compat                             # nested, hidden, second pass, shade patterns, a fragment that throws
node ab.mjs --engine webkit --page covered upstream=upstream mine=../../build/compat   # interleaved rounds, for a busy machine
```

`ab.mjs` loads every build once per round in turn, so that all see the same stretches of a machine that is busy with
something else, and reports the median with the range (`--page real|covered|pbm|testsuite`; `label=impl@levers` for a
lever of the test build). Compare builds within one run of it.

**Mixed pages: `tests/parity/mixedpages.mjs`.** Seeded random pages of corpus fragments of every kind (svg, dom,
canvas; separated or not; every direction, shading, border) in random containers, laid out by upstream and by the
shim and compared in DOM, canvas pixels, boxes as left, boxes after a fresh layout, log and exceptions. It is the
volume test for batching, which the fixed pages cannot give, and how the rule for WebKit was found
(`js/compat/README.md`): `node mixedpages.mjs --impl ../../build/compat --pages 250 --seed 5`; `--only <seed>
--detail` lists the elements that differ for one page, `--save` writes its HTML. Multi-column containers are left out
unless `--multicol`. Firefox leaves the boxes of a multi-column block 1/60 px apart depending on when the page is written (DJE-79):
upstream polls for the font with timers and the shim waits on a promise, so they write after different numbers of layout ticks (max 0.267 px
over 2000 pages; upstream differs from itself on 0.7% of pages); the DOM, canvases and boxes after a fresh layout are always the same. It is gated
in Firefox with an allowance on the boxes as left: `node mixedpages.mjs --impl ../../build/compat --engines firefox --multicol --left-allowance 0.6 --pages 100`
(the pages that fall within it are counted in the output).

Consistent mode has its own stand-in for `hierojax` on these pages (`tests/bench/consistent-shim.js`):
`node tests/bench/make-consistent.mjs`, then `--impl ../../build/consistent-bench`.

### The wall benchmark, consistent mode in the browser, Workers and loading

```sh
cargo build --release -p hieroxide --example wall                    # the native side, tests/bench/wall.rs
node tools/build-consistent.mjs && node tools/build-compat.mjs
node tests/bench/wall.mjs [--longline] [--sizes 1000,5000,20000,50000]   # out/wall-<platform>.json
node tests/bench/consistent.mjs      # ways of writing consistent mode's output into a page
node tests/bench/worker.mjs          # layout on the main thread against in a Worker
node tests/bench/load.mjs            # how to load: hints, embedded or separate, over a modelled network
```

`wall.mjs`: sets of about 1k, 5k, 20k and 50k signs, as many short fragments (the lines of the real pages in a
seeded order; 50,000 signs are 1,963 of them, none repeated), natively and in the three engines; per size: layout time,
peak memory (`/usr/bin/time -l` natively; the module's memory, which only grows, in the browser, and the JS heap in
Chromium), the placed glyphs, the bytes printed, and the time until the browser has laid out the output
(`innerHTML`, a forced layout) for text and for path output. Compat and upstream are timed on the same fragments as
`<span>`s of one page, upstream with a timeout (`--upstream-timeout`, 240 s; a size it does not finish is reported
and so are the larger ones). `--longline` adds one fragment of N signs. `consistent.mjs` writes the covered
fragments into a page in the ways it lists and times the writes and the layout owed; `worker.mjs` measures how long
the main thread is blocked; `load.mjs` runs five ways of loading through a proxy that adds brotli, a round trip and
a bandwidth (`local`, `fast`: 50 ms and 12 Mbit/s, `slow`: 200 ms and 1.6 Mbit/s).

**Measured (Mac, M-series; `out/wall-mac-arm64.json`, three runs per cell, the machine shared with another build).**
Layout of a set of N signs (many short fragments), then the page's own layout of the output:

| N signs | native layout (peak RSS) | wasm layout in Chromium / Firefox / WebKit | browser layout of the text output, same order | of the path output | compat, call + layout | upstream, call + layout |
|---|---|---|---|---|---|---|
| 1,012 | 27 ms (10 MB) | 43 / 51 / 45 ms | 39 / 20 / 33 ms | 35 / 36 / 45 ms | 54 / 72 / 98 ms | 81 / 98 / 114 ms |
| 5,010 | 63 ms (11 MB) | 92 / 109 / 91 ms | 82 / 61 / 88 ms | 80 / 102 / 134 ms | 139 / 191 / 252 ms | 231 / 260 / 369 ms |
| 20,021 | 143 ms (12 MB) | 206 / 238 / 197 ms | 231 / 199 / 271 ms | 285 / 328 / 417 ms | 458 / 540 / 725 ms | 796 / 761 / 1,395 ms |
| 50,012 | 275 ms (13 MB, 7 MB at start) | 394 / 459 / 379 ms | 513 / 464 / 638 ms | 632 / 744 / 950 ms | 1,009 / 1,173 / 1,559 ms | 2,134 / 1,669 / 4,635 ms |

Upstream finishes every size in every engine (no timeout was reached). Nothing is superlinear in the layout: native
time per sign falls from 27 to 5.5 us over the sizes and is still falling, because a fixed part (about 20 ms: the
first fragments' outline reads) is spread over more signs; the marginal cost is 4.4 us a sign between 20k and 50k. The
browser's layout of text output is linear (50k signs: 5.7 MB of markup, 75k text elements). Path output (main at 5205bd6) is 38 MB
of markup for 50k signs (0.76 KB a sign against 0.11 KB for text), which costs the browser 1.2 to 1.6 times as long as
the text, 81 MB of JS heap in Chromium, and 520 ms of native printing against 13 ms for text.
Upstream in WebKit is the one mildly superlinear curve (4,635 ms for 2.5 times the signs of 1,395: exponent 1.3; the
page is laid out again between fragments). One fragment of N signs: native 2.1, 9, 34, 88 ms and 8.5, 12.5, 27, 66 MB
at 1k, 5k, 20k, 50k: linear in time and in memory (about 1.1 KB a sign beyond a 8 MB floor); in the browser 10.7, 26, 77,
179 ms in Chromium for the text. Native layout is 1.4 times faster than wasm in Chromium.

**Consistent mode in the browser** (`consistent.mjs`, 5,333 fragments, Chromium / Firefox / WebKit, writes + layout owed
+ two frames, median of 5, ms; the wasm layout is 936 / 1,066 / 890 and does not change): `render` as it is 1,146 /
1,224 / 1,642; `contain: layout style` on each fragment 1,405 / 1,268 / 1,658 (worse in Chromium by 23%, no effect
elsewhere); `contain: size layout style` 1,396 / 1,236 / 1,646; `content-visibility: auto` 1,147 / 1,242 / 1,638 (none:
it needs a block-level box, and the fragments are inline-block); all of a block's fragments in one write 1,102 / 1,242
/ 1,532 (4% and 7% less in Chromium and WebKit, 1.5% more in Firefox). `render` does not read layout, so there is no
read to batch. Nothing was changed in `render`. Against compat on the same page (call + layout, `ab.mjs` with the
consistent stand-in): real page 195 against 218 (0.90), 209 against 229 (0.91), 224 against 319 (0.70); covered 2,196
against 2,228 (0.99), 2,671 against 3,233 (0.83), 2,812 against 5,219 (0.54), in Chromium, Firefox, WebKit. A proposed
margin for "consistent beats compat on the same page": at most 1.03 times compat's call + layout in every engine on
both pages (the ranges of one run reach 8% on the covered page in Chromium, 3% elsewhere), and 0.90 or less on the real
page. Chromium on the covered page is at the margin's edge (0.99), where it was 0.86 before compat reused its canvases.

**A Worker** (`worker.mjs`): `layout()` runs in a Worker as it is (`init` checks for `document`). For 5,333 fragments the main
thread is blocked 963 / 1,363 / 881 ms when it lays them out itself and 10 / 9 / 9 ms with a Worker; the answer arrives
after 1,021 / 1,123 / 922 ms cold (the Worker's own start included) against 962 / 1,363 / 880 on the main thread, and
after 781 / 868 / 697 ms from a Worker that is already running. So it is cheap (a dozen lines) and costs 6% and 5% of
latency cold in Chromium and WebKit; the markup still has to be written on the main thread.

**A cache of measurements** was tried as a question: the same line 3,000 times costs 9.1 us a sign natively, distinct
lines 7.7, 20 lines repeated 6.3: repeating does not make layout cheaper, so what the core keeps (outlines read once,
the memo) is not what the time is spent on, and a bigger cache of measurements would not help. Only a cache of whole
results for identical text and options would, and that is the caller's.

Batching moves the page's style and layout work out of the `processFragmentsNow` call: it is
still owed when the call returns, so `run.mjs` reports it (`layoutAfterMs`, a forced layout
right after) and `totalWithLayoutMs`. Compare implementations on that figure, not on `totalMs`
alone. `tests/parity/run.mjs` calls `processFragmentNow` per fragment, so the batching is only
exercised by `pagecheck.mjs` (and `batchedge.mjs`); the per-fragment gate covers the canvas reuse and
`fontwait`.

## Sizes: `tools/size-check.mjs`

What a browser downloads, in bytes of brotli at quality 11, each file on its own and added: compat is
`hieroxide_wasm_bg.wasm` + `hierojax.js`, consistent is `hieroxide_outline_bg.wasm` + `hieroxide_outline.js` +
`index.js`. The limits are in `tools/size-limits.json`: consistent 100,000 B (the product's); compat a ratchet just
above what it reached, with its target (75,000 B) beside it. The same command runs on CI (the `size` job of
`.github/workflows/golden.yml`, on every push and pull request) and fails when a build is over.

```sh
(cd tools && npm ci)                          # uglify-js, pinned: the build's only JavaScript dependency
node tools/size-check.mjs --build             # build compat and consistent (minified, wasm-opt -O3), then measure
node tools/size-check.mjs --build --paths     # also build/consistent-paths: reported, not limited
node tools/size-check.mjs                     # measure what is in build/
```

The tool is node's own brotli (`zlib`, library 1.1.0 in node 24; the `brotli` 1.2.1 command line gives the same
bytes for these files), so a size depends on the node version only through that library; CI pins node 24.24.0, rustc
1.99.1 (also `rust-toolchain.toml`), wasm-bindgen 0.2.130 and binaryen `version_133`, which is what the limits were set with. `tools/wasm-sizes.mjs` and `twiggy` (not a dependency; `cargo install twiggy`) say
where the bytes of a `--keep-names` build go. `node tools/build-compat.mjs --no-minify` leaves a script readable.

`node tests/golden/textcopy.mjs new.tsv [--old old.tsv]` reads the output of `cargo run --release -p hieroxide-outline
--example fragments -- consistent new.tsv` and says what the text printer copies against the source, and (with an
older run) that only hidden text moved.

## Licence headers: `tools/spdx-check.mjs`

Every first-party source file starts with `// SPDX-License-Identifier: GPL-3.0-only` (the second line after a shebang):
the Rust files under `crates/`, `hieroxide-tables/` and `tests/`, and the `.mjs` files of `tools/` and the `.mjs`, `.js`,
`.ts` and `.d.ts` files of `tests/` and `js/`. `src/` and `docs/` are upstream's and have none. `node tools/spdx-check.mjs`
exits 1 and lists the files that lack the line. The generated tables get it from `tools/gen-tables.mjs`, so regenerating
keeps it (`node tools/gen-tables.mjs --check` verifies that too).

## Releasing: `tools/release.mjs` and `.github/workflows/release.yml`

A release is the files on a GitHub release (nothing goes to crates.io or npm). `tools/release.mjs` builds them into
`dist/` (ignored by the repository); the workflow builds the same on CI and drafts the release.

```sh
(cd tools && npm ci)
node tools/release.mjs                        # JavaScript bundles, the CLI for this host, SHA256SUMS
node tools/release.mjs --only web             # hierojax-compat-<v>.zip, hierojax-compat-embedded-<v>.zip, hieroxide-js-<v>.zip, hieroxide-js-paths-<v>.zip
node tools/release.mjs --only cli             # hieroxide-<v>-<rust target>.tar.gz (.zip on Windows)
node tools/release.mjs --only sums            # SHA256SUMS over what is in dist/
node tools/release.mjs --tag v0.1.0           # fails unless the tag is v<version in Cargo>
```

`<v>` is the version in `crates/hieroxide-cli/Cargo.toml` (the other crates must agree). The script fails if a build is over
its limit in `tools/size-limits.json` (it runs `size-check.mjs --build --paths`), or if a file that goes into an archive holds
a path of the build machine (the home folder, the checkout, `.cargo`, `.rustup`: `tools/remap.mjs`). Every cargo build of the
tools passes `--remap-path-prefix` for those folders (`trim-paths` is not stable in cargo 1.99.1), so a panic location in the
wasm or the CLI reads `crates/hieroxide-core/src/parser.rs` or `/rustc/<hash>/library/..`. The archives are written by
`tools/archive.mjs`: sorted entries, the time of the commit (or `SOURCE_DATE_EPOCH`), fixed owners and modes, so a rebuild with
the same toolchain, wasm-bindgen and wasm-opt gives the same bytes and the same `SHA256SUMS`.

Every archive points to its corresponding source (GPL-3.0-only): `README.txt` has a `Source:` line with the tree of the tag,
`https://github.com/storskegg/rust-hierojax-wasm32/tree/v<version>`; every `.wasm` in an archive has a custom section named
`source` holding that URL (`tools/wasm-custom.mjs` appends it at release time, so the builds and the size numbers do not
change; read it with `WebAssembly.Module.customSections(module, 'source')`); and every shipped JavaScript file starts with a
`/*! Hieroxide <version> | GPL-3.0-only | source: <url> */` line. The embedded drop-in has the README line and the banner only:
its module is base64 inside `hierojax.js`.

The shipped wasm modules do not export `set_profile` and `timings`: the benchmarks' profile hooks are behind the Cargo feature
`test-levers` of `hieroxide-wasm` (and a no-op pair in `hieroxide-wasm-outline`'s `compat-api`), which only
`tools/build-compat.mjs --test-levers` and the `compat-outline` build of `tools/build-consistent.mjs` turn on.

**The workflow** runs on a `v*` tag push and by hand (Actions, release, Run workflow). Jobs: `web` (Linux: the bundles, with the
pins of the `size` job of `golden.yml`: Rust 1.99.1, wasm-bindgen 0.2.130, binaryen `version_133` with its sha256, node
24.24.0); `cli` (one job each for Linux x86_64, macOS x86_64, macOS arm64 and Windows x86_64: `node tools/release.mjs --only
cli`); `draft` (downloads the artifacts, writes `SHA256SUMS` and runs `gh release create --draft` on
`storskegg/rust-hierojax-wasm32`). The release is a draft, named after the tag: look at it, then publish it by hand. A manual run is a dry run: its
draft is `dryrun-v<version>-<run id>`, titled "DRY RUN, do not publish", on the commit it ran on; delete it afterwards. To release: bump the versions in the crates, update `CHANGELOG.md` and commit. Then, on that commit, run
`node tools/release.mjs --only web --tag v<version>` and see the golden workflow pass: the crate version changes the
compat size by about 130 B, so the size check has to run after the bump, as CI's will. Build with the same wasm-opt as CI
(binaryen `version_133`, first on `PATH`; `wasm-opt --version` says which; it is hash-checked: sha256
`ad66da82ac13f163e424b1643f16c6dfcccc98b5966296b43e52d3cab04f84a8`, from `binaryen-version_133-arm64-macos.tar.gz` of the
WebAssembly/binaryen release `version_133`, kept at `~/.local/opt/binaryen-version_133`; re-check it with `shasum -a 256 -c` in its
`download/`), and before tagging compare the sha256 of the four local web zips in `dist/` with the same files of the CI draft (a manual
run of the workflow on that commit) with `node tools/compare-release.mjs --release dryrun-v<version>-<run id> --only 'hierojax-compat-*.zip,hieroxide-js-*.zip'`: they
must be identical (it exits non-zero on a mismatch or a missing file). Only then tag `v<version>` and push the tag. A pushed tag is never moved: if its release fails, the fix goes out under the next version.
The tests of the release and build tools are in `tests/tools/` and run with `node --test "tests/tools/*.test.mjs"`: `tools/compare-release.mjs` with fixture files and a fake `gh`, and the build scripts with and without `uglify-js` with fixture files and fake build tools.
After the tag, and right before you publish the release, run the same command against the tag's draft (`--release v<version> --only 'hierojax-compat-*.zip,hieroxide-js-*.zip'`), and for the CLI archives `node tools/compare-release.mjs --release dryrun-v<version>-<run id> --against v<version> --only 'hieroxide-[0-9]*'`; the CLI archives must now be identical, all four of them. This comparison is a required release step, kept so that a regression in reproducibility shows. Any difference stops the release and is reported to the security review before publishing. Do not skip this run: a release's digests are read as its draft is at that moment, so it must be the last check, right before publishing.

## `jsnum`: `tests/jsnum/` and `crates/hieroxide-core/src/jsnum.rs`

JS number semantics in Rust (`toFixed`, `String(number)`, `Math.round`, `Number(string)`).

```sh
cargo clean                                                 # before a direct cargo test, as above
cargo test --workspace                                      # unit tests
cargo test --release -p hieroxide-core matches_real_js -- --ignored --nocapture
```

The ignored test spawns `node tests/jsnum/gen.mjs` (4 seeded shards, 3M doubles each, plus
2M strings; `JSNUM_CASES`, `JSNUM_SHARDS` and `NODE` override) and compares every result with
what real JS computed. About 10 seconds in release mode. `number_to_string` (shortest digits) and
`number_from_str` are our own, with no use of the standard library's float formatting or parsing (that was 38 KB of
code and 12 KB of tables in the compat wasm); `JSNUM_CASES=8000000 JSNUM_SHARDS=8` checks 64M doubles and the
same 2M strings.

## Full gate: `tools/full-gate.zsh`

Every suite and check above that runs locally and gives a pass or a fail, one step at a time except for the two
browser lanes described below:

```sh
zsh tools/full-gate.zsh <checkout> <logdir>
```

In order: the Node and `wasm-opt` versions; `spdx-check.mjs`, `gen-tables.mjs --check` and `tests/tools/`; the
native tests (`cargo test --workspace`, the golden test, `jsnum`'s ignored test, `tests/parser/run.mjs`); the
installs, the corpus and the stress corpus; the builds (`size-check.mjs --build --paths`, the embedded and test
builds, `build/consistent-bench`, the CLI last, because every build cleans `target/` first); the parity unit tests,
one file at a time; then, per engine, `selfcheck.mjs`, the port against upstream (in corpus order,
shuffled and on the stress corpus), `realpages.mjs` and the corpus page (also with `forcebatch`), `pagecheck.mjs`,
`batchedge.mjs`, `mixedpages.mjs`, the golden engines, `tests/stack`, every `tests/paths` script (never
`selection.mjs --clipboard`) and the device harness in Playwright; `minfont.mjs` in Chromium and Firefox,
multi-column pages and the golden run with `resistFingerprinting` in Firefox; last `tests/paths/bytes.mjs` and
`tests/types`. The comment at the end of the script lists what it leaves out and why: what records or rewrites
files, benchmarks and reports, the device runs, the site options (another repository), downloads of tools and
browsers, and what runs
on CI or at release only.

Chromium's per-engine steps run beside WebKit's, as two lanes that each keep the order above; when both have
ended, Firefox's run alone, then the rest one at a time. Where both lanes would write the same place, the gate
names the engine in it (`out/selfcheck-summary-<engine>.json`, `tests/paths/out/<name>-<engine>`).

Each step's output goes to `<logdir>/<step>.log`. The script prints a START and a PASS or FAIL line per step, and
`DONE fails=N expected=M` last; a failing step does not stop the run. The exit status is 1 if `fails` is above 0
and 0 if it is 0 (failures counted in `expected=` alone leave it 0). The two lanes' lines interleave; a lane that
ends before its last step counts one more failure. INT, TERM or HUP while the lanes run stops them and their
processes and exits non-zero. On Node 26
the `node-24` step prints `FAIL node-24 (expected on v26 until Node 24.24.0 is installed locally)` and counts in `expected=`, not `fails=`;
on any other wrong version it is an ordinary FAIL in `fails=`, and every other step, a size step included, always counts in `fails=`. It takes no lock and cleans nothing: run it under the
machine's build-slot lock if there is one, and remove `target/`, `build/`, the `node_modules` folders and the
`out/` folders afterwards (the script's header lists them). It refuses to start (exit 2) unless `<checkout>` holds
`tools/full-gate.zsh` and a `Cargo.toml` with `[workspace]`. A run needs the network: the three `npm ci` steps
(`tests/parity`, `tools`, `tests/types`, all with `--ignore-scripts`) fetch the locked packages from the npm registry.
No browser is ever downloaded. It takes several hours, so it is run in full at
release time or when the machines are idle; a branch runs the suites its change touches.

Node 24 is the supported version (CI pins 24.24.0). Node 26 also runs every step, but its sizes are not
authoritative: `size-check.mjs` measures with node's own brotli, which can differ, and CI's `size` job is the one
that counts. Any other major version is unsupported.
