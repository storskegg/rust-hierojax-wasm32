# Runbook

How to work on Hieroxide by hand: setting up, building, testing and releasing. What Hieroxide does and how to use it is in the
[README](../README.md). Every test suite is described in [`tests/README.md`](../tests/README.md).

## 1. What this repository is

A Rust and WebAssembly port of [hierojax](https://github.com/nederhof/hierojax) by Dr Mark-Jan Nederhof. It ships as files on GitHub releases: the
JavaScript bundles and the `hieroxide` command. Nothing goes to crates.io or npm.

| Folder | What is in it |
|---|---|
| `crates/hieroxide-core` | The port of hierojax's parser and layout |
| `crates/hieroxide-outline` | Consistent mode: glyph sizes from the font's outlines |
| `crates/hieroxide`, `crates/hieroxide-cli` | The Rust API and the command line |
| `crates/hieroxide-wasm`, `crates/hieroxide-wasm-outline` | The WebAssembly modules: compat and consistent |
| `hieroxide-tables` | Unicode code point tables. No other crate here uses them |
| `js/` | The JavaScript that is shipped around the modules |
| `tools/`, `tests/` | The build and release scripts; the test suites |
| `src/`, `docs/` | hierojax's own files, and its font. **Never edit them:** the parity tests compare against them. Only `docs/LICENSING.md` and this page are ours |

The git remote `upstream` is hierojax itself. Nothing is pushed there.

## 2. Setting up a new Mac

| What | How to check | What you should see |
|---|---|---|
| Rust, from `rust-toolchain.toml` | `rustc --version` in the checkout | 1.99.1; `rustup` installs it on first use |
| Node 24 | `node --version` | `v24` (the tests on GitHub use 24.24.0) |
| wasm-bindgen, the version in `Cargo.lock` | `wasm-bindgen --version` | 0.2.130 |
| wasm-opt 133, for release builds | `wasm-opt --version` | 133 |
| `gh`, signed in | `gh auth status` | your account |
| Git access to GitHub, for pushing | `ssh -T git@github.com` (if the checkout uses SSH) | a greeting with your user name |
| Playwright's browsers, for the browser tests | `ls ~/Library/Caches/ms-playwright` | chromium, firefox and webkit |

**wasm-bindgen:**

```bash
cargo install --locked wasm-bindgen-cli --version 0.2.130
```

**wasm-opt.** Homebrew's binaryen is newer and gives different bytes, so a release needs version 133 from its own folder. Download
`binaryen-version_133-arm64-macos.tar.gz` from the [WebAssembly/binaryen release `version_133`](https://github.com/WebAssembly/binaryen/releases/tag/version_133)
into an empty folder, and check it there before unpacking:

```bash
echo "ad66da82ac13f163e424b1643f16c6dfcccc98b5966296b43e52d3cab04f84a8  binaryen-version_133-arm64-macos.tar.gz" | shasum -a 256 -c
```

```bash
mkdir -p ~/.local/opt && tar xzf binaryen-version_133-arm64-macos.tar.gz -C ~/.local/opt
```

Put it first on `PATH` in each terminal you build a release in:

```bash
export PATH=$HOME/.local/opt/binaryen-version_133/bin:$PATH
```

**The build tool's one dependency:**

```bash
(cd tools && npm ci)
```

**The browsers.** Nothing here downloads them for you. After `npm ci` in `tests/parity`, `npx playwright install` there fetches the ones that belong to the
pinned Playwright version. That's needed again whenever that version changes.

Only `gh` and pushing with git need you to sign in. Nothing else needs a password, key or token.

## 3. Daily work

Every build script empties `target/` and its own output folder first. Run `cargo clean` yourself before a direct `cargo build` or `cargo test`.

| To do this | Run |
|---|---|
| All Rust tests | `cargo test --workspace` |
| Consistent mode against its reference files | `cargo test -p hieroxide-outline --test golden` |
| The command line | `cargo build --release -p hieroxide-cli`, then `target/release/hieroxide --help` |
| The compat script | `node tools/build-compat.mjs` (into `build/compat/`) |
| The JavaScript module | `node tools/build-consistent.mjs --only consistent` (into `build/consistent/`) |
| Build both and check their download sizes | `node tools/size-check.mjs --build` |
| Check the licence line in every source file | `node tools/spdx-check.mjs` |
| Check the tables against hierojax's data | `node tools/gen-tables.mjs --check` |
| The release tools' own tests | `node --test "tests/tools/*.test.mjs"` |

**Does it still do what hierojax does?** This compares the two over about 19,800 fragments, here in Chromium. Build the compat script first.

```bash
cd tests/parity
```

```bash
PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 npm ci
```

```bash
node corpus/build.mjs
```

```bash
node run.mjs --engine chromium --run-id A
```

```bash
node run.mjs --engine chromium --impl ../../build/compat --run-id W
```

```bash
node compare.mjs out/upstream-chromium-A.json.gz out/compat-chromium-W.json.gz --ignore-parse-error-text
```

The last command exits with 0 when they agree. Do the same with `firefox` and `webkit`, one at a time.

**Everything at once:**

```bash
zsh tools/full-gate.zsh "$PWD" /path/to/a/log/folder
```

Run it from the top of the checkout. It takes about two and a half hours. Each step prints PASS or FAIL, the last line must say `fails=0`, and the script then exits with 0.
The Chromium and WebKit steps run side by side, so their lines are mixed. It leaves its files behind;
the comment at the top of the script has the commands that remove them.

**Never** run `tests/paths/selection.mjs` with `--clipboard`: it replaces what's on your clipboard.

On GitHub, every push and pull request runs the `golden` workflow: the consistent-mode tests, the tests of the Rust API and the command line, and the size
check. **It runs no browsers then,** so a green `golden` says nothing about them. The full run on your Mac covers them. The browser part of `golden` and
`parity (linux)` are started by hand.

## 4. Releasing, by hand

`<V>` is the new version without a `v`, such as `0.2.6`. Any change to a file in `tests/golden` changes the output, and has to be in the changelog.

1. **Set the version** in line 3 of all seven files: `crates/*/Cargo.toml` and `hieroxide-tables/Cargo.toml`. Then let `Cargo.lock` follow, without moving
   anything else:

   ```bash
   cargo update --offline --workspace
   ```

2. **Write the entry in `CHANGELOG.md`,** commit and push to `main`.
3. **Run everything** (section 3), and wait until the `golden` workflow passes on that commit:

   ```bash
   gh run list --repo storskegg/rust-hierojax-wasm32 --workflow golden.yml --limit 3
   ```

4. **Build the four web zips** with wasm-opt 133 first on `PATH`. This also checks the sizes, which has to happen after the new version is set, because the
   version alone moves the compat build by about 130 bytes:

   ```bash
   node tools/release.mjs --only web --tag v<V>
   ```

5. **Do a dry run on GitHub.** It builds everything and makes a draft release called `dryrun-v<V>-<run id>`:

   ```bash
   gh workflow run release.yml --repo storskegg/rust-hierojax-wasm32 --ref main
   ```

   ```bash
   gh run list --repo storskegg/rust-hierojax-wasm32 --workflow release.yml --limit 1
   ```

6. **Compare your zips with the dry run's.** Every line must say `match`:

   ```bash
   node tools/compare-release.mjs --release dryrun-v<V>-<run id> --only 'hierojax-compat-*.zip,hieroxide-js-*.zip'
   ```

7. **Tag the commit and push the tag.** `<COMMIT>` is the one the dry run was built from:

   ```bash
   git tag -a v<V> -m "Hieroxide <V>" <COMMIT>
   ```

   ```bash
   git push origin v<V>
   ```

   The workflow builds everything again and makes the real draft, called `v<V>`.
8. **Write the release notes** in the shape of the last release's: what changed, the font's size and SHA-256, the licence and the checksums. Put them on the draft:

   ```bash
   gh release edit v<V> --repo storskegg/rust-hierojax-wasm32 --notes-file <file>
   ```

9. **Compare again, as the very last thing before publishing.** First your web zips with the draft, then the four command line archives of the dry run with the
   draft's. If anything differs, stop: don't publish until you know why.

   ```bash
   node tools/compare-release.mjs --release v<V> --only 'hierojax-compat-*.zip,hieroxide-js-*.zip'
   ```

   ```bash
   node tools/compare-release.mjs --release dryrun-v<V>-<run id> --against v<V> --only 'hieroxide-[0-9]*'
   ```

10. **Publish:**

    ```bash
    gh release edit v<V> --repo storskegg/rust-hierojax-wasm32 --draft=false --latest
    ```

11. **Delete the dry run's draft,** and only that one:

    ```bash
    gh release delete dryrun-v<V>-<run id> --repo storskegg/rust-hierojax-wasm32
    ```

12. **Check it as a user would.** Download the release's files into an empty folder, and run this there:

    ```bash
    shasum -a 256 -c SHA256SUMS
    ```

Only the newest three releases stay on GitHub. Older ones are deleted; their tags stay.

## 5. When a release is bad

**Never move or delete a tag;** GitHub refuses it for `v*` tags too. The fix goes out under the next version, even if the release was never published. `v0.2.0` and `v0.2.2` are tags like that.

The steps for a release that is already published haven't been needed yet, so nobody has tried them.

- **Not published yet:** delete the draft, fix the fault and start again at step 1 with the next version.
- **Already published:** make the release before it the latest again, so that people who follow "latest" get the good one. Then release the fix.

  ```bash
  gh release edit v<THE ONE BEFORE> --repo storskegg/rust-hierojax-wasm32 --latest
  ```

  The bad release can still be downloaded. Say at the top of its notes that it shouldn't be used, and which version to use instead. The new notes
  replace the old ones, so start from a copy of those:

  ```bash
  gh release edit v<V> --repo storskegg/rust-hierojax-wasm32 --notes-file <file>
  ```

- **Nobody must download its files at all:** delete the release. Its files are then gone from GitHub, but the tag stays. Never add `--cleanup-tag`, which
  tries to delete the tag as well:

  ```bash
  gh release delete v<V> --repo storskegg/rust-hierojax-wasm32
  ```

- **People who already have it** can take the files of the release before it. A website that serves the compat script puts the old `hierojax.js` and
  `hieroxide_wasm_bg.wasm` back, always both together.

## 6. Errors, and what to do

| You see | What to do |
|---|---|
| `uglify-js is not installed` | `(cd tools && npm ci)` |
| `size check failed: a build is over its limit` | Look at what grew. The compat limit sits just above the build on purpose. Raise it in `tools/size-limits.json` only as a decision, with the reason in its note |
| Your web zips don't match the ones from GitHub | Usually another `wasm-opt`: `wasm-opt --version` must say 133. Then check Rust, wasm-bindgen and that both were built from the same commit |
| `gen-tables.mjs --check` finds a difference | hierojax's data in `src/` changed. Run `node tools/gen-tables.mjs`, and read the diff |
| The golden test fails | The output changed. If that wasn't the intention, it's a bug. If it was, `tests/golden/README.md` says how to write new reference files |
| Playwright can't find a browser | Its version changed. Run `npx playwright install` in `tests/parity` |
| Tests in `tests/parity` are skipped | The compat build is missing: `node tools/build-compat.mjs` |
| A macOS job of the release workflow is cancelled, "not acquired by Runner" | GitHub had no machine free: `gh run rerun <run id> --failed --repo storskegg/rust-hierojax-wasm32` |
| `gh` shows hierojax's releases or runs | It took `upstream`. Always add `--repo storskegg/rust-hierojax-wasm32` |

## 7. Scripts

| Script | What it does | What it writes | Reaches the internet |
|---|---|---|---|
| `tools/build-compat.mjs` | Builds the compat script | `target/`, `build/compat/` | No |
| `tools/build-consistent.mjs` | Builds the JavaScript module | `target/`, `build/consistent…/` | No |
| `tools/size-check.mjs [--build] [--paths]` | Checks the download sizes against `tools/size-limits.json` | Only with `--build` | No |
| `tools/release.mjs [--only web\|cli\|sums] [--tag v<V>]` | Builds the release files | `target/`, `build/`, `dist/` | No |
| `tools/compare-release.mjs` | Compares release files by their SHA-256 | No | Yes, through `gh`; reads only |
| `tools/gen-tables.mjs [--check]` | Makes the Rust tables from hierojax's data | `crates/hieroxide-core/src/tables/`; nothing with `--check` | No |
| `tools/spdx-check.mjs` | Checks the licence line of every source file | No | No |
| `tools/full-gate.zsh <checkout> <log folder>` | Runs every local suite | `target/`, `build/`, the tests' `out/` folders | Yes, for `npm ci` |
| `tools/size-report.mjs`, `tools/wasm-sizes.mjs`, `tools/stack-probe.mjs` | Measure sizes and stack use | `target/`, or nothing | No |

Cargo also downloads the crates in `Cargo.lock` the first time it builds. `tools/stack-probe.mjs` also needs `wasm-tools` installed and a finished
compat build. All of these scripts can be run again safely. The other files in `tools/` are parts of these.

## 8. Accounts and access

There are no keys or secrets in this repository, and nothing here is signed. Pushing, tagging and publishing need write access to
[storskegg/rust-hierojax-wasm32](https://github.com/storskegg/rust-hierojax-wasm32) on GitHub. The release workflow uses the token GitHub gives it for each run.
