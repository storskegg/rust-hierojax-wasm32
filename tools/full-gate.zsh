#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-only
# Full gate for Hieroxide: every suite and check that tests/README.md (and tests/golden/README.md,
# tests/devices/README.md and the headers of tests/parser/run.mjs and tests/stack/browsers.mjs) says to
# run locally. One step at a time, except that Chromium's browser steps run beside WebKit's: two lanes, each
# one step at a time in the same order, started after the installs, builds and parity unit tests and both
# waited for. Firefox's steps and what follows run alone, so Firefox is never running beside another browser
# of this gate.
#
# Usage. The script takes no lock itself. It builds for hours, so run it under the machine's
# build-slot lock if you have one (take the slot first, give it back afterwards, on pass or fail):
#
#   zsh tools/full-gate.zsh <checkout> <logdir>
#
# Each step's output goes to <logdir>/<step>.log; stdout gets START/PASS/FAIL lines (those of the two lanes
# interleave) and, last, DONE fails=N expected=M. A failed step does not stop the run. The exit status is 1
# if N is above 0 and 0 if it is 0; a refused start exits 2. Only the node-24 step, and only when the running
# Node's major version is 26, counts its FAIL in expected= (until Node 24.24.0 is installed locally), which
# does not change the exit status; on any other wrong version it counts in fails=, like every other step. A
# lane that ends before its last step counts one more in fails=. The lanes also leave lane-<engine>.done
# (and .fails) in <logdir>. INT, TERM or HUP while the lanes run stops them and the processes they started,
# and exits non-zero (130, 143, 129) with no DONE line.
#
# Cleanup is the caller's, afterwards (the gate leaves all of it behind):
#   cargo clean
#   rm -rf build dist tools/node_modules tests/parity/node_modules tests/types/node_modules \
#          tests/parity/out tests/parity/corpus/corpus.json \
#          tests/parser/out tests/paths/out tests/devices/out
#
# Node: 24 is the supported version (CI pins 24.24.0). Node 26 also runs every step, but its sizes are not
# authoritative and the node-24 step prints its expected FAIL. Any other major version is unsupported and the
# node-24 step fails for real.
#
# Needs: Node (above), binaryen version_133 (put first on PATH below), Playwright's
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
lane=''
# In a lane (a subshell) a failure is also written to a file, because its fails= is lost with the subshell.
step() { local name=$1; shift; echo "START $name"; if "$@" > $LOG/$name.log 2>&1; then echo "PASS $name"; else echo "FAIL $name (exit $?)"; fails=$((fails+1)); if [[ -n $lane ]]; then echo $name >> $LOG/lane-$lane.fails; fi; fi; }
# The node-24 step only: its FAIL counts in expected= when the running Node's major is 26, else in fails=.
step_node24() { echo "START node-24"; if "$@" > $LOG/node-24.log 2>&1; then echo "PASS node-24"; else local rc=$?; if [[ $(node -p 'process.versions.node.split(".")[0]' 2>/dev/null) == 26 ]]; then echo "FAIL node-24 (expected on v26 until Node 24.24.0 is installed locally)"; expected=$((expected+1)); else echo "FAIL node-24 (exit $rc)"; fails=$((fails+1)); fi; fi; }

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
# tests/README.md, Releasing: the tests of tools/compare-release.mjs. zsh expands the pattern inside the step's
# own shell, so no match fails this step (node exits 0 on a quoted pattern that matches nothing).
step tools-tests zsh -c 'node --test tests/tools/*.test.mjs'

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
# that only one browser is open at once; this is `npm test`'s command otherwise, except that zsh
# expands the pattern, so that no matching file fails the step.
# ---------------------------------------------------------------------------------------------

# tests/README.md, Parity harness: `npm test`, the canonicalizer and allowlist tests, in all three engines.
step parity-unit zsh -c 'cd tests/parity && node --test --test-concurrency=1 test/*.test.mjs'

# ---------------------------------------------------------------------------------------------
# Browsers, one engine per run: Chromium beside WebKit, then Firefox alone
# ---------------------------------------------------------------------------------------------

# Every step of one engine, in order. No step here may build, run cargo or install: two engines run at once.
# Whatever two engines would both write gets the engine in its name (--summary, --out).
engine_steps() {
  local e=$1
  # tests/README.md, Parity harness, Gate: selfcheck.mjs: upstream against upstream, runs A, B and S.
  # Its run A (out/upstream-$e-A.json.gz) is the upstream side of the compare and of --corpus-page below.
  step selfcheck-$e zsh -c "cd tests/parity && node selfcheck.mjs --engines $e --summary out/selfcheck-summary-$e.json"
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
  step paths-pixels-$e node tests/paths/pixels.mjs --engines $e --out tests/paths/out/pixels-$e
  # NEVER add --clipboard to selection.mjs: it replaces the real clipboard (tests/README.md, Path blocks, selection.mjs; CLAUDE.md).
  step paths-selection-$e node tests/paths/selection.mjs --engines $e --out tests/paths/out/selection-$e
  step paths-wasm-$e node tests/paths/wasm.mjs --engines $e
  step paths-host-$e node tests/paths/host.mjs --engines $e --out tests/paths/out/host-$e
  step paths-gestures-$e node tests/paths/gestures.mjs --engines $e --out tests/paths/out/gestures-$e
  step paths-rescript-$e node tests/paths/rescript.mjs --engines $e --out tests/paths/out/rescript-$e
  # tests/devices/README.md, the opening section: the device harness checked in Playwright's engines (no device).
  step devices-harness-$e node tests/devices/playwright.mjs --engines $e
}

# One lane: an engine's steps, then the mark that says it reached the end. A TERM or HUP sent to the whole
# process group reaches the lane too: it must stay, so that stop_lanes still finds its processes under it.
# (A handler, not an ignored signal, so the lane's children do not inherit it. INT is already ignored in a
# background subshell.)
run_lane() {
  lane=$1
  trap ':' TERM HUP
  engine_steps $1
  : > $LOG/lane-$1.done
}

# The processes under the given PIDs (and those PIDs), by parent PID. Reads the table once per call.
tree() {
  local -A kids
  local pid ppid
  ps -A -o pid=,ppid= | while read -r pid ppid; do kids[$ppid]+=" $pid"; done
  local -a todo=($@) all=()
  while (( ${#todo} )); do
    pid=$todo[1]; shift todo
    all+=($pid)
    todo+=(${=kids[$pid]:-})
  done
  print -r -- ${(u)all}
}

# Stop the lanes and everything they started, and nothing else: only PIDs found under the lanes' own PIDs.
# The lane shells are frozen first, so they start no further step; their children get TERM (Playwright closes
# its browsers on it) and whatever is left after 10 s, or was started meanwhile, gets KILL.
stop_lanes() {
  trap '' INT TERM HUP PIPE
  local -a roots found seen new live
  local pid stat i
  # $! covers a lane started just before the signal, not yet in lane_pids.
  for pid in $lane_pids $!; do (( pid > 1 )) && roots+=($pid); done
  roots=(${(u)roots})
  (( ${#roots} )) || return 0
  kill -STOP $roots 2>/dev/null
  found=($(tree $roots))
  seen=(${found:|roots})
  if (( ${#seen} )); then kill -TERM $seen 2>/dev/null; fi
  for i in {1..100}; do
    live=()
    if (( ${#seen} )); then ps -o pid=,stat= -p ${(j:,:)seen} | while read -r pid stat; do [[ $stat == Z* ]] || live+=($pid); done; fi
    (( ${#live} )) || break
    sleep 0.1
  done
  # Freeze what is left until no new process appears, then kill it all.
  seen=($live)
  while true; do
    found=($(tree $roots $seen))
    new=(${found:|roots})
    new=(${new:|seen})
    (( ${#new} )) || break
    kill -STOP $new 2>/dev/null
    seen+=($new)
  done
  kill -KILL $seen $roots 2>/dev/null
  wait
}

lane_pids=()
rm -f $LOG/lane-{chromium,webkit}.{fails,done}
trap 'stop_lanes; echo "full-gate: interrupted (INT)" >&2; exit 130' INT
trap 'stop_lanes; echo "full-gate: interrupted (TERM)" >&2; exit 143' TERM
trap 'stop_lanes; echo "full-gate: interrupted (HUP)" >&2; exit 129' HUP
for e in chromium webkit; do
  run_lane $e &
  lane_pids+=($!)
done
wait
trap - INT TERM HUP
# The lanes' failures, and one for a lane that did not reach its last step.
for e in chromium webkit; do
  if [[ -f $LOG/lane-$e.fails ]]; then fails=$((fails + $(grep -c '' $LOG/lane-$e.fails))); fi
  if [[ ! -f $LOG/lane-$e.done ]]; then echo "FAIL lane-$e (did not finish; steps are missing)"; fails=$((fails+1)); fi
done

engine_steps firefox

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
exit $(( fails > 0 ))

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
