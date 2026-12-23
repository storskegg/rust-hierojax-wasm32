// SPDX-License-Identifier: GPL-3.0-only
// compare.mjs --corpus: the groups of a run over another corpus (the stress corpus) come from that
// corpus, so that the allowlist's entries by group apply. Made-up runs and corpus; no browser.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const COMPARE = path.join(HERE, '..', 'compare.mjs');

const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'compare-corpus-'));
test.after(() => fs.rmSync(dir, { recursive: true, force: true }));

const write = (name, obj) => {
  const f = path.join(dir, name);
  fs.writeFileSync(f, JSON.stringify(obj));
  return f;
};
const run = (name, impl, results) =>
  write(name, { meta: { impl, engine: 'chromium', corpusSha256: 'made-up' }, results });
const compare = (...args) => spawnSync(process.execPath, [COMPARE, ...args], { encoding: 'utf8' });

const corpus = write('corpus.json', {
  items: [
    { id: 'made-up-0', group: 'depth', class: 'stress' },
    { id: 'made-up-1', group: 'wide', class: 'stress' },
  ],
});
const a = run('a.json', 'upstream', { 'made-up-0': { text: 'x' }, 'made-up-1': { text: 'y' } });
const depth = run('depth.json', 'compat', { 'made-up-0': { text: 'changed' }, 'made-up-1': { text: 'y' } });
const other = run('other.json', 'compat', { 'made-up-0': { text: 'x' }, 'made-up-1': { text: 'changed' } });

test('a differing "depth" fragment is allowlisted with --corpus', () => {
  const r = compare(a, depth, '--corpus', corpus);
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.match(r.stdout, /differing 1 \(1 allowlisted, 0 not\)/);
});

test('a differing fragment of another group still fails', () => {
  const r = compare(a, other, '--corpus', corpus);
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stdout, /differing 1 \(0 allowlisted, 1 not\)/);
  assert.match(r.stdout, /- made-up-1 \(stress, wide\)/);
});

test('a missing or unreadable corpus file is an error', () => {
  const bad = path.join(dir, 'bad.json');
  fs.writeFileSync(bad, 'not JSON');
  for (const file of [path.join(dir, 'no-such.json'), bad, '']) {
    const r = compare(a, depth, '--corpus', file);
    assert.notEqual(r.status, 0, file);
    assert.match(r.stderr, /ENOENT|JSON/);
    assert.doesNotMatch(r.stdout, /allowlisted/);
  }
});

const haveMain = fs.existsSync(path.join(HERE, '..', 'corpus', 'corpus.json'));

test('without --corpus the depth fragment still fails', { skip: !haveMain && 'corpus/corpus.json is missing' }, () => {
  const r = compare(a, depth);
  assert.equal(r.status, 1, r.stdout + r.stderr);
  assert.match(r.stdout, /differing 1 \(0 allowlisted, 1 not\)/);
  assert.match(r.stdout, /- made-up-0 \(\?, \?\)/);
});
