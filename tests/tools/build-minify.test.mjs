// SPDX-License-Identifier: GPL-3.0-only
// tools/build-consistent.mjs and tools/build-compat.mjs with and without uglify-js: `--no-minify` works
// without it, and without the flag the run stops before anything is cleaned or built. The scripts are
// copied into a fresh temporary directory, so no installed uglify-js is found from there, with fixture
// sources, and cargo, rustc, wasm-bindgen and wasm-opt are replaced by programs that only log their call.
//
//   node --test "tests/tools/*.test.mjs"
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const TOOLS = fileURLToPath(new URL('../../tools/', import.meta.url));
const MESSAGE = 'tools/minify.mjs: uglify-js is not installed; run `npm ci` in tools/ (or build with --no-minify)';

const FAKES = {
  cargo: '',
  rustc: `console.log('/fake/sysroot');`,
  'wasm-bindgen': `
if (args[0] === '--version') {
  console.log('wasm-bindgen 0.0.0');
} else {
  const after = (flag) => (args.includes(flag) ? args[args.indexOf(flag) + 1] : undefined);
  const name = after('--out-name') ?? path.basename(args.at(-1), '.wasm');
  fs.mkdirSync(after('--out-dir'), { recursive: true });
  fs.writeFileSync(path.join(after('--out-dir'), name + '.js'), '// glue of ' + name + '\\n');
  fs.writeFileSync(path.join(after('--out-dir'), name + '_bg.wasm'), 'wasm');
}`,
  'wasm-opt': `fs.copyFileSync(args[args.indexOf('-o') - 1], args[args.indexOf('-o') + 1]);`,
};

const URL_OF_WASM = `new URL('hieroxide_wasm_bg.wasm', hieroxideScriptUrl)`;
const SOURCES = {
  'Cargo.lock': 'name = "wasm-bindgen"\nversion = "0.0.0"\n',
  'js/compat/hierojax.js': `// the shim
//#test-levers begin
const HIEROXIDE_TEST_BUILD = true;
//#test-levers end
// Hieroxide compat:
hieroxideWasmReady = wasm_bindgen({ module_or_path: ${URL_OF_WASM} }).then(() => {
\t\thieroxideCompat = new wasm_bindgen.Compat();
});
`,
  'js/hieroxide/index.js': '// the new API\nexport const answer = 42;\n',
  'js/hieroxide/compat-outline-prelude.js': '// the prelude\n',
  'js/hieroxide/compat-fallback.js': '// the hook\n',
};

/** A checkout with the scripts and their fixtures; `uglify` installs a stand-in that marks what it is given. */
function checkout(t, { uglify = false } = {}) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'build-minify-')));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const write = (file, text, mode) => {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
    fs.writeFileSync(path.join(root, file), text, { mode });
  };
  for (const name of ['build-consistent', 'build-compat', 'minify', 'remap', 'clean', 'strip-test-levers']) {
    write(`tools/${name}.mjs`, fs.readFileSync(path.join(TOOLS, `${name}.mjs`), 'utf8'));
  }
  for (const [file, text] of Object.entries(SOURCES)) write(file, text);
  for (const [name, body] of Object.entries(FAKES)) {
    write(`bin/${name}`, `#!/usr/bin/env node
const fs = require('node:fs');
const path = require('node:path');
const args = process.argv.slice(2);
fs.appendFileSync(${JSON.stringify(path.join(root, 'calls.log'))}, '${name} ' + args[0] + '\\n');
${body}
`, 0o755);
  }
  if (uglify) write('node_modules/uglify-js/index.js', `exports.minify = (source) => ({ code: '/*minified*/' + source });\n`);
  return root;
}

function run(root, script, args = []) {
  const env = { ...process.env, HOME: root, PATH: [path.join(root, 'bin'), path.dirname(process.execPath), process.env.PATH].join(path.delimiter) };
  delete env.NODE_PATH;
  delete env.HIEROXIDE_CLEANED;
  return spawnSync(process.execPath, [path.join(root, 'tools', script), ...args], { cwd: root, env, encoding: 'utf8', timeout: 60_000 });
}

const read = (root, file) => fs.readFileSync(path.join(root, file), 'utf8');

test('build-compat --no-minify builds without uglify-js and leaves the script readable', (t) => {
  const root = checkout(t);
  const r = run(root, 'build-compat.mjs', ['--no-minify']);
  assert.equal(r.status, 0, r.stderr);
  assert.equal(read(root, 'build/compat/hierojax.js'), `// glue of hieroxide_wasm\n\n${SOURCES['js/compat/hierojax.js'].replace(/\/\/#test-levers begin[\s\S]*?\/\/#test-levers end\n/, '')}`);
});

test('build-consistent --no-minify builds without uglify-js and leaves the scripts readable', (t) => {
  const root = checkout(t);
  const r = run(root, 'build-consistent.mjs', ['--no-minify']);
  assert.equal(r.status, 0, r.stderr);
  for (const name of ['consistent', 'consistent-paths']) {
    assert.equal(read(root, `build/${name}/index.js`), SOURCES['js/hieroxide/index.js']);
    assert.equal(read(root, `build/${name}/hieroxide_outline.js`), '// glue of hieroxide_outline\n');
  }
  assert.equal(read(root, 'build/compat-outline/hierojax.js'), `// glue of hieroxide_wasm_outline\n\n${SOURCES['js/hieroxide/compat-outline-prelude.js']}\n${SOURCES['js/compat/hierojax.js']}`);
  assert.equal(read(root, 'build/compat-fallback/hieroxide_outline_compat.js'), '// glue of hieroxide_outline_compat\n');
  assert.match(read(root, 'build/compat-fallback/hierojax.js'), /\/\/ the hook\n\n\/\/ Hieroxide compat:\n.*hieroxideChooseCompat/);
});

for (const [script, folder] of [['build-compat.mjs', 'compat'], ['build-consistent.mjs', 'consistent']]) {
  test(`${script} without uglify-js and without --no-minify stops before it cleans or builds`, (t) => {
    const root = checkout(t);
    const marker = path.join(root, 'build', folder, 'marker');
    fs.mkdirSync(path.dirname(marker), { recursive: true });
    fs.writeFileSync(marker, 'kept');
    const r = run(root, script);
    assert.equal(r.status, 1);
    assert.equal(r.stderr, `${MESSAGE}\n`);
    assert.equal(fs.readFileSync(marker, 'utf8'), 'kept');
    assert.equal(fs.existsSync(path.join(root, 'calls.log')), false, 'no tool was called');
  });

  test(`${script} minifies when uglify-js is installed`, (t) => {
    const root = checkout(t, { uglify: true });
    const r = run(root, script);
    assert.equal(r.status, 0, r.stderr);
    const out = folder === 'compat' ? 'build/compat/hierojax.js' : 'build/consistent/index.js';
    assert.match(read(root, out), /^\/\*minified\*\//);
  });
}
