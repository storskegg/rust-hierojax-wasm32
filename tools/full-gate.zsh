#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
# Full gate for Hieroxide: every suite and check that tests/README.md (and tests/golden/README.md,
# tests/devices/README.md and the headers of tests/parser/run.mjs and tests/stack/browsers.mjs) says to
# run locally. One step at a time; browser steps run one engine per run, so Firefox is never running
# beside another browser of this gate.
#
# Usage. The script takes no lock itself. It builds for hours, so run it under the machine's
# build-slot lock if you have one (take the slot first, give it back afterwards, on pass or fail):
#
#   zsh tools/full-gate.zsh <checkout> <logdir>
#
# Each step's output goes to <logdir>/<step>.log; stdout gets START/PASS/FAIL lines and, last,
# DONE fails=N expected=M. A failed step does not stop the run. Only the node-24 step, and only when the running
# Node's major version is 26, counts its FAIL in expected= (until Node 24.24.0 is installed locally); on any other
# wrong version it counts in fails=, like every other step.
#
# Cleanup is the caller's, afterwards (the gate leaves all of it behind):
#   cargo clean
#   rm -rf build dist tools/node_modules tests/parity/node_modules tests/types/node_modules \
#          tests/parity/out tests/parity/corpus/corpus.json \
#          tests/parser/out tests/paths/out tests/devices/out
#
# Needs: Node 24 (tests/README.md, the opening paragraph), binaryen version_133 (put first on PATH below), Playwright's
# cached browsers in ~/Library/Caches/ms-playwright, and the network: the three `npm ci` steps (tests/parity, tools,
# tests/types) fetch the locked packages from the npm registry, with install scripts off (--ignore-scripts).
# No browser is ever downloaded. Several hours.
set -u
export PATH=$HOME/.local/opt/binaryen-version_133/bin:$PATH

ROOT=${1:?usage: zsh ${0:t} <checkout> <logdir>}
LOG=${2:?usage: zsh ${0:t} <checkout> <logdir>}
# Refuse to start, before any cargo clean or rm, unless ROOT is a Hieroxide checkout.
if [[ ! -f $ROOT/tools/full-gate.zsh || ! -f $ROOT/Cargo.toml ]] || ! grep -q '^\[workspace\]' $ROOT/Cargo.toml; then
  echo "full-gate: $ROOT is not a Hieroxide checkout (needs tools/full-gate.zsh and a Cargo.toml with [workspace]); not starting" >&2
  exit 2
fi
cd $ROOT || exit 2
mkdir -p $LOG
fails=0
expected=0
step() { local name=$1; shift; echo "START $name"; if "$@" > $LOG/$name.log 2>&1; then echo "PASS $name"; else echo "FAIL $name (exit $?)"; fails=$((fails+1)); fi; }
# The node-24 step only: its FAIL counts in expected= when the running Node's major is 26, else in fails=.
step_node24() { echo "START node-24"; if "$@" > $LOG/node-24.log 2>&1; then echo "PASS node-24"; else local rc=$?; if [[ $(node -p 'process.versions.node.split(".")[0]' 2>/dev/null) == 26 ]]; then echo "FAIL node-24 (expected on v26 until Node 24.24.0 is installed locally)"; expected=$((expected+1)); else echo "FAIL node-24 (exit $rc)"; fails=$((fails+1)); fi; fi; }

ENGINES=(chromium firefox webkit)

# ---------------------------------------------------------------------------------------------
# Preconditions
# ---------------------------------------------------------------------------------------------

# tests/README.md, opening paragraph: "Everything here needs Node 24" (CI pins 24.24.0, Sizes; sizes depend on node's brotli).
step_node24 node -e 'console.log(process.version, "brotli", process.versions.brotli); process.exit(process.versions.node.split(".")[0] === "24" ? 0 : 1)'
# tests/README.md, Releasing: build with binaryen version_133 first on PATH; `wasm-opt --version` says which.
step wasm-opt-133 zsh -c 'wasm-opt --version && wasm-opt --version | grep -q 133'

# ---------------------------------------------------------------------------------------------
# No build needed
# ---------------------------------------------------------------------------------------------

# tests/README.md, Licence headers: node tools/spdx-check.mjs.
step spdx node tools/spdx-check.mjs
# tests/README.md, Licence headers: `node tools/gen-tables.mjs --check` (the generated tables match upstream's data).
step gen-tables node tools/gen-tables.mjs --check
# tests/README.md, Releasing: the tests of tools/compare-release.mjs, `node --test tests/tools/`.
step tools-tests node --test tests/tools/

# ---------------------------------------------------------------------------------------------
# Native (cargo). Each of these cleans target/ first (tests/README.md, the opening paragraphs), so they all run
# before the builds below: a later `cargo clean` would remove the CLI that tests/paths needs.
# ---------------------------------------------------------------------------------------------

# tests/README.md, the opening paragraphs, jsnum (unit tests) and Path blocks, the API and the command line
# (api.rs, corpus.rs, outlines.rs, cli.rs, vd.rs, the fill unit tests); tests/parser/fixtures.rs is a [[test]] of hieroxide-core.
step cargo-test zsh -c 'cargo clean && cargo test --workspace'
# tests/golden/README.md, the commands and the table (native.rs): the native reference test of consistent mode.
step outline-golden cargo test -p hieroxide-outline --test golden
# tests/README.md, jsnum: the ignored test against real JS; the opening paragraphs: cargo clean before a direct cargo test.
step jsnum zsh -c 'cargo clean && cargo test --release -p hieroxide-core matches_real_js -- --ignored --nocapture'
# tests/parser/run.mjs header; tests/README.md, Parser: the parser differential test against upstream's jison
# parser. Generates into tests/parser/out (git-ignored), cleans and builds examples/parser_dump itself.
step parser node tests/parser/run.mjs

# ---------------------------------------------------------------------------------------------
# Installs and the corpus
# ---------------------------------------------------------------------------------------------

# tests/README.md, the opening paragraph and Parity harness; tests/golden/README.md, the commands: the parity install, no browser download.
step parity-npm zsh -c 'cd tests/parity && PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 npm ci --silent --ignore-scripts'
# tests/README.md, Sizes: uglify-js, the build's only JavaScript dependency. Before any build.
step tools-npm zsh -c 'cd tools && npm ci --silent --ignore-scripts'
# tests/README.md, Parity harness: the corpus (corpus/corpus.json, git-ignored) and the check against manifest.json.
step corpus zsh -c 'cd tests/parity && node corpus/build.mjs && node corpus/build.mjs --check'
# tests/README.md, Parity harness, Stress corpus: writes tests/parity/out/stress.json.
step stress-corpus zsh -c 'cd tests/parity && node corpus/stress.mjs'

# ---------------------------------------------------------------------------------------------
# Builds. Every build script runs `cargo clean` and removes only its own build/<name> folder
# (tools/clean.mjs), so these sit side by side. Order: size check first (it builds build/compat,
# build/consistent and build/consistent-paths), then the other builds, then the CLI last of all.
# ---------------------------------------------------------------------------------------------

# tests/README.md, Sizes: build compat, consistent and consistent-paths, then measure against
# tools/size-limits.json. This is also the build of build/compat, build/consistent and build/consistent-paths
# that every later step uses (tests/README.md, Parity harness and The test build; tests/golden/README.md, the commands).
step size node tools/size-check.mjs --build --paths
# tests/README.md, Parity harness (Real pages) and The test build: the build with the module inside the script, for realpages' testsuite.html.
step build-embedded node tools/build-compat.mjs --embed --out build/embedded
# tests/README.md, The test build, and the levers of the compat shim: build/compat-test, for --levers runs, pagecheck and batchedge.
step build-compat-test node tools/build-compat.mjs --test-levers
# tests/README.md, The test build: build/embedded-test, for realpages with --levers and --embedded.
step build-embedded-test node tools/build-compat.mjs --embed --test-levers --out build/embedded-test
# tests/README.md, Path blocks (rescript.mjs) and Mixed pages: build/consistent-bench, which tests/paths/rescript.mjs loads.
step build-consistent-bench node tests/bench/make-consistent.mjs
# tests/README.md, Path blocks, the API and the command line: tests/paths needs `cargo build --release -p hieroxide-cli`. Last build: nothing after this cleans target/.
step build-cli zsh -c 'cargo clean && cargo build --release -p hieroxide-cli'

# ---------------------------------------------------------------------------------------------
# Parity unit tests. After the builds: the compat tests in tests/parity/test skip themselves when
# build/compat or build/embedded is missing. The files run one at a time (--test-concurrency=1) so
# that only one browser is open at once; this is `npm test`'s command otherwise.
# ---------------------------------------------------------------------------------------------

# tests/README.md, Parity harness: `npm test`, the canonicalizer and allowlist tests, in all three engines.
step parity-unit zsh -c 'cd tests/parity && node --test --test-concurrency=1 "test/*.test.mjs"'

# ---------------------------------------------------------------------------------------------
# Browsers, one engine per run
# ---------------------------------------------------------------------------------------------

for e in $ENGINES; do
  # tests/README.md, Parity harness, Gate: selfcheck.mjs: upstream against upstream, runs A, B and S.
  # Its run A (out/upstream-$e-A.json.gz) is the upstream side of the compare and of --corpus-page below.
  step selfcheck-$e zsh -c "cd tests/parity && node selfcheck.mjs --engines $e"
  # tests/README.md, Parity harness, Gate for the port: the compat build over the corpus, compared with upstream's run A.
  step run-wasm-$e zsh -c "cd tests/parity && node run.mjs --engine $e --impl ../../build/compat --run-id W"
  step cmp-$e zsh -c "cd tests/parity && node compare.mjs out/upstream-$e-A.json.gz out/compat-$e-W.json.gz --ignore-parse-error-text"
  # tests/README.md, Parity harness, Shuffled, port against upstream: --shuffle 7 on both sides, full corpus.
  step shuffle-up-$e zsh -c "cd tests/parity && node run.mjs --engine $e --shuffle 7 --run-id S7"
  step shuffle-wasm-$e zsh -c "cd tests/parity && node run.mjs --engine $e --impl ../../build/compat --shuffle 7 --run-id S7"
  step shuffle-cmp-$e zsh -c "cd tests/parity && node compare.mjs out/upstream-$e-S7.json.gz out/compat-$e-S7.json.gz --ignore-parse-error-text"
  # tests/README.md, Parity harness, Stress corpus: both over out/stress.json, then compare as usual.
  step stress-up-$e zsh -c "cd tests/parity && node run.mjs --engine $e --corpus out/stress.json --run-id X"
  step stress-wasm-$e zsh -c "cd tests/parity && node run.mjs --engine $e --corpus out/stress.json --impl ../../build/compat --run-id X"
  step stress-cmp-$e zsh -c "cd tests/parity && node compare.mjs out/upstream-$e-X.json.gz out/compat-$e-X.json.gz --ignore-parse-error-text --corpus out/stress.json"
  # tests/README.md, Parity harness, Real pages: every page of docs/ in scope, with the embedded build for testsuite.html.
  step realpages-$e zsh -c "cd tests/parity && node realpages.mjs --impl ../../build/compat --embedded ../../build/embedded --engines $e"
  # tests/README.md, Parity harness, Real pages (--corpus-page): the corpus in one page, one processFragments() (needs out/upstream-$e-A.json.gz).
  step corpuspage-$e zsh -c "cd tests/parity && node realpages.mjs --impl ../../build/compat --corpus-page --engines $e"
  # tests/README.md, Parity harness, Real pages: testsuite.html and the corpus page again with the lever forcebatch (the test builds);
  # the boxes as left are left out there (--fresh-layout, --ignore-boxes), nothing else may differ.
  step realpages-forcebatch-$e zsh -c "cd tests/parity && node realpages.mjs --impl ../../build/compat --embedded ../../build/embedded --pages testsuite.html --levers batch,fontwait,forcebatch --fresh-layout --engines $e"
  step corpuspage-forcebatch-$e zsh -c "cd tests/parity && node realpages.mjs --impl ../../build/compat --corpus-page --levers batch,fontwait,forcebatch --ignore-boxes --engines $e"
  # tests/README.md, Real pages, The test build and Benchmarks: pagecheck, both passes (the second takes build/compat-test itself).
  step pagecheck-$e zsh -c "cd tests/parity && node pagecheck.mjs --impl ../../build/compat --engines $e"
  # tests/README.md, Real pages and The test build: batchedge, both ways (the forced run takes build/compat-test itself).
  step batchedge-$e zsh -c "cd tests/bench && node batchedge.mjs --impl ../../build/compat --engines $e"
  # tests/README.md, Mixed pages: the volume test for batching.
  step mixedpages-$e zsh -c "cd tests/parity && node mixedpages.mjs --impl ../../build/compat --pages 250 --seed 5 --engines $e"
  # tests/golden/README.md, the commands: consistent mode's output against hashes.txt.gz, at 22 and 40 px.
  step golden-$e node tests/golden/engines.mjs --engines $e
  # tests/golden/README.md, the commands: the same in a shuffled order.
  step golden-shuffle-$e node tests/golden/engines.mjs --engines $e --shuffle 7 --sizes 40
  # tests/stack/browsers.mjs header; tests/README.md, Nesting depth: 64-257 levels of nesting through build/compat.
  step stack-$e node tests/stack/browsers.mjs --engines $e
  # tests/README.md, Path blocks, the API and the command line (tests/paths): page, pixels, selection, wasm, host, gestures, rescript.
  step paths-page-$e node tests/paths/page.mjs --engines $e
  step paths-pixels-$e node tests/paths/pixels.mjs --engines $e
  # NEVER add --clipboard to selection.mjs: it replaces the real clipboard (tests/README.md, Path blocks, selection.mjs; CLAUDE.md).
  step paths-selection-$e node tests/paths/selection.mjs --engines $e
  step paths-wasm-$e node tests/paths/wasm.mjs --engines $e
  step paths-host-$e node tests/paths/host.mjs --engines $e
  step paths-gestures-$e node tests/paths/gestures.mjs --engines $e
  step paths-rescript-$e node tests/paths/rescript.mjs --engines $e
  # tests/devices/README.md, the opening section: the device harness checked in Playwright's engines (no device).
  step devices-harness-$e node tests/devices/playwright.mjs --engines $e
done

# tests/README.md, Path blocks and A minimum font size: minfont, Chromium and Firefox only (WebKit has no minimum-font setting).
for e in chromium firefox; do
  step paths-minfont-$e node tests/paths/minfont.mjs --engines $e
done

# tests/README.md, Mixed pages: multi-column pages, gated in Firefox with an allowance on the boxes as left.
step multicol-firefox zsh -c 'cd tests/parity && node mixedpages.mjs --impl ../../build/compat --engines firefox --multicol --left-allowance 0.6 --pages 100'
# tests/golden/README.md, the commands: Firefox with privacy.resistFingerprinting at 40 px.
step golden-firefox-rfp node tests/golden/engines.mjs --engines firefox --sizes 40 --prefs '{"privacy.resistFingerprinting":true}'

# ---------------------------------------------------------------------------------------------
# No browser, needs the CLI
# ---------------------------------------------------------------------------------------------

# tests/README.md, Path blocks, the API and the command line: bytes per block, raw, gzip and brotli (a report; fails only if the CLI fails).
step paths-bytes node tests/paths/bytes.mjs

# tests/README.md, Path blocks (tests/types, from its committed lockfile): the .d.ts tests.
step types zsh -c 'cd tests/types && npm ci --silent --ignore-scripts && npm test'

echo "DONE fails=$fails expected=$expected"

# ---------------------------------------------------------------------------------------------
# Left out, and why
# ---------------------------------------------------------------------------------------------
# Records or updates files:
#   node corpus/build.mjs --update                          rewrites corpus/manifest.json (README, Parity harness)
#   HIEROXIDE_GOLDEN_UPDATE=1 cargo test ... --test golden  rewrites the golden files (golden/README, the commands)
#   node tests/golden/mkcorpus.mjs                          rewrites tests/golden/corpus.tsv.gz (golden/README, the commands)
#   HIEROXIDE_CLI_UPDATE=1 cargo test -p hieroxide-cli      rewrites tests/cli/golden (README, Path blocks)
#   node tests/bench/run.mjs --record                       writes baselines/ (README, Benchmarks)
#   node tests/parser/mkfixtures.mjs                        rewrites tests/parser/fixtures.txt
# Benchmarks and measurements (timings or reports, no pass/fail):
#   tests/bench/run.mjs, ab.mjs, profile.mjs, table.mjs, variants.mjs, make-control.mjs, wall.mjs (+ the wall
#   example), consistent.mjs, worker.mjs, load.mjs (README, Benchmarks and the sections under it); tests/parser/bench.rs;
#   tools/stack-probe.mjs (prints the peak stack use, no gate); tools/wasm-sizes.mjs; tools/size-report.mjs.
#   tests/golden/drift.mjs, collisions.mjs and the compat-outline run against upstream (golden/README, the table
#   and Against upstream): a fidelity report, about 95.6% identical by design, so a compare there always exits 1.
#   tests/golden/textcopy.mjs (README, Sizes): a report on a TSV from the fragments example, old against new.
#   The fitting tools: examples/fit.rs and tests/golden/replay.mjs (golden/README, How the constants were fitted).
# Report only, not gated:
#   node selfcheck.mjs --hardened (README, Parity harness, Gate: selfcheck.mjs): Firefox with resistFingerprinting is recorded, not gated.
# Needs a device or a browser Playwright cannot drive:
#   tests/devices/server.mjs, run.mjs (safari, ios, android, a phone), report.mjs (devices/README, Running on the targets).
# Needs another repository:
#   the site-options runs, run.mjs/realpages.mjs with SITE=/path/to/the/site (README, Parity harness, Site options).
#   (tests/parity/test/config.test.mjs, in parity-unit, covers the site options of the compat build.)
# Downloads of tools and browsers (the npm ci steps above do fetch their locked packages):
#   cargo install twiggy (README, Sizes); npx playwright install (CI only; nothing downloads browsers locally).
# CI-only or release-only:
#   .github/workflows/parity.yml and golden.yml's Linux runs; compare.mjs --mode linux-vs-mac (a report on a CI
#   artifact, README, Parity harness, Linux); tools/release.mjs (README, Releasing; the release order runs it itself);
#   tools/compare-release.mjs against a draft or tag (needs gh and a draft; its own tests are in tools-tests).
# Redundant:
#   node tools/size-check.mjs (no --build) and --build without --paths: covered by the size step.
#   node tools/build-compat.mjs and build-consistent.mjs --only consistent: the size step builds both the same way.
#   A separate upstream run A: selfcheck writes out/upstream-<engine>-A.json.gz.
# Diagnostics only:
#   build-compat.mjs --no-minify / --keep-names, mixedpages --only/--detail/--save/--self, run.mjs --prefs H.
