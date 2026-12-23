// SPDX-License-Identifier: GPL-3.0-only
// tools/compare-release.mjs: match, mismatch, missing files on either side, a bad SHA256SUMS line and the
// release modes, with fixture files in a temporary directory and `gh` replaced by a function.
//
//   node --test "tests/tools/*.test.mjs"
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { main } from '../../tools/compare-release.mjs';

const sha = (s) => crypto.createHash('sha256').update(s).digest('hex');
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'compare-release-'));
test.after(() => fs.rmSync(dir, { recursive: true, force: true }));

fs.mkdirSync(path.join(dir, 'dist'));
fs.writeFileSync(path.join(dir, 'dist', 'a.zip'), 'alpha');
fs.writeFileSync(path.join(dir, 'dist', 'b.zip'), 'beta');
fs.writeFileSync(path.join(dir, 'dist', 'c.tar.gz'), 'gamma');

function run(args, releases) {
  const lines = [];
  const errs = [];
  const code = main(args, { cwd: dir, releases: () => releases, out: (s) => lines.push(s), err: (s) => errs.push(s) });
  return { code, lines, errs };
}
const sums = (name, text) => (fs.writeFileSync(path.join(dir, name), text), name);
const asset = (name, hex) => ({ name, digest: hex === null ? null : `sha256:${hex}` });
const release = (tag, assets, draft = true) => ({ tag_name: tag, draft, assets });

test('--sums: every file matches', () => {
  const f = sums('ok.sums', `${sha('alpha')}  a.zip\n${sha('beta')} *b.zip\n`);
  const r = run(['--sums', f], []);
  assert.equal(r.code, 0);
  assert.deepEqual(r.lines.map((l) => l.split(/\s+/)[0]), ['match', 'match']);
});

test('--sums: a differing file is a MISMATCH and exits 1', () => {
  const f = sums('bad.sums', `${sha('alpha')}  a.zip\n${sha('other')}  b.zip\n`);
  const r = run(['--sums', f], []);
  assert.equal(r.code, 1);
  assert.match(r.lines[0], /^match\s+a\.zip/);
  assert.match(r.lines[1], /^MISMATCH\s+b\.zip/);
});

test('--sums: a file missing from the sums, and one missing locally, exit 1', () => {
  const f = sums('missing.sums', `${sha('alpha')}  a.zip\n${sha('zeta')}  z.zip\n`);
  const r = run(['--sums', f], []);
  assert.equal(r.code, 1);
  assert.ok(r.lines.some((l) => /^missing\s+b\.zip.*not in sums/.test(l)));
  assert.ok(r.lines.some((l) => /^missing\s+z\.zip.*not in local/.test(l)));
});

test('--sums: a bad line exits 2 and names the line', () => {
  const f = sums('garbage.sums', `${sha('alpha')}  a.zip\nnot a digest line\n`);
  const r = run(['--sums', f], []);
  assert.equal(r.code, 2);
  assert.match(r.errs.join('\n'), /garbage\.sums:2/);
  assert.equal(run(['--sums', sums('short.sums', 'abc123  a.zip\n')], []).code, 2);
});

test('--sums: a file name twice exits 2 and names the file and the line, also with equal hashes', () => {
  const f = sums('dup.sums', `${sha('alpha')}  a.zip\n${sha('beta')}  b.zip\n${sha('other')}  a.zip\n`);
  const r = run(['--sums', f], []);
  assert.equal(r.code, 2);
  assert.match(r.errs.join('\n'), /dup\.sums:3.*a\.zip/);
  const same = run(['--sums', sums('dup-same.sums', `${sha('alpha')}  a.zip\n${sha('alpha')} *a.zip\n`)], []);
  assert.equal(same.code, 2);
  assert.match(same.errs.join('\n'), /dup-same\.sums:2.*a\.zip/);
});

test('--only keeps the matching names on both sides', () => {
  const f = sums('all.sums', `${sha('alpha')}  a.zip\n${sha('beta')}  b.zip\n${sha('nope')}  c.tar.gz\n`);
  assert.equal(run(['--sums', f, '--files', 'dist/*'], []).code, 1);
  assert.equal(run(['--sums', f, '--files', 'dist/*', '--only', '*.zip'], []).code, 0);
});

test('--files: an exact path that does not exist is missing, not ignored', () => {
  const f = sums('one.sums', `${sha('alpha')}  a.zip\n`);
  const r = run(['--sums', f, '--files', 'dist/a.zip,dist/gone.zip']);
  assert.equal(r.code, 1);
  assert.ok(r.lines.some((l) => /^missing\s+gone\.zip/.test(l)));
});

test('--release: match, mismatch and a missing asset, matched by tag_name', () => {
  const rel = [
    release('dryrun-v1.0.0-7', [asset('a.zip', sha('alpha')), asset('b.zip', sha('different')), asset('SHA256SUMS', sha('s'))]),
    release('v0.9.0', []),
  ];
  const r = run(['--release', 'dryrun-v1.0.0-7', '--only', '*.zip'], rel);
  assert.equal(r.code, 1);
  assert.match(r.lines[0], /^match\s+a\.zip/);
  assert.match(r.lines[1], /^MISMATCH\s+b\.zip/);
  const ok = run(['--release', 'dryrun-v1.0.0-7', '--files', 'dist/a.zip', '--only', 'a.zip'], rel);
  assert.equal(ok.code, 0);
  assert.equal(run(['--release', 'v0.9.0', '--only', '*.zip'], rel).code, 1); // the assets are missing
});

test('--release: an unknown tag, an asset without a digest', () => {
  assert.equal(run(['--release', 'v9.9.9'], [release('v1.0.0', [])]).code, 2);
  const r = run(['--release', 'v1', '--files', 'dist/a.zip'], [release('v1', [asset('a.zip', null)])]);
  assert.equal(r.code, 1);
  assert.match(r.lines[0], /^MISMATCH\s+a\.zip/);
});

test('--release --against: compares the two releases and needs no local files', () => {
  const same = [release('x', [asset('c.tar.gz', 'a'.repeat(64))]), release('y', [asset('c.tar.gz', 'A'.repeat(64))])];
  assert.equal(run(['--release', 'x', '--against', 'y'], same).code, 0);
  const diff = [
    release('x', [asset('c.tar.gz', 'a'.repeat(64)), asset('w.zip', 'b'.repeat(64))]),
    release('y', [asset('c.tar.gz', 'a'.repeat(64)), asset('w.zip', 'c'.repeat(64)), asset('extra.zip', 'd'.repeat(64))]),
  ];
  const r = run(['--release', 'x', '--against', 'y'], diff);
  assert.equal(r.code, 1);
  assert.ok(r.lines.some((l) => /^MISMATCH\s+w\.zip/.test(l)));
  assert.ok(r.lines.some((l) => /^missing\s+extra\.zip.*not in x/.test(l)));
  assert.equal(run(['--release', 'x', '--against', 'y', '--only', 'c.*'], diff).code, 0);
});

test('bad arguments exit 2', () => {
  assert.equal(run([], []).code, 2);
  assert.equal(run(['--sums', 'a', '--release', 'b'], []).code, 2);
  assert.equal(run(['--against', 'b'], []).code, 2);
  assert.equal(run(['--bogus'], []).code, 2);
});

// The asset list of the real v0.2.5 release: the draft has five .zip files, but a local web build has four.
test('v0.2.5 asset names: the web-zip --only of the README passes, plain *.zip does not', () => {
  const names = [
    'hierojax-compat-0.2.5.zip',
    'hierojax-compat-embedded-0.2.5.zip',
    'hieroxide-0.2.5-aarch64-apple-darwin.tar.gz',
    'hieroxide-0.2.5-x86_64-apple-darwin.tar.gz',
    'hieroxide-0.2.5-x86_64-pc-windows-msvc.zip',
    'hieroxide-0.2.5-x86_64-unknown-linux-gnu.tar.gz',
    'hieroxide-js-0.2.5.zip',
    'hieroxide-js-paths-0.2.5.zip',
    'SHA256SUMS',
  ];
  const web = names.filter((n) => /^hi(erojax-compat|eroxide-js)-.*\.zip$/.test(n));
  assert.equal(web.length, 4);
  for (const n of web) fs.writeFileSync(path.join(dir, 'dist', n), n);
  const rel = [release('dryrun-v0.2.5-1', names.map((n) => asset(n, sha(n))))];
  const args = ['--release', 'dryrun-v0.2.5-1', '--files', 'dist/hi*-0.2.5.zip,dist/hi*-*-0.2.5.zip'];
  const only = 'hierojax-compat-*.zip,hieroxide-js-*.zip';
  const ok = run([...args, '--only', only], rel);
  assert.equal(ok.code, 0, ok.lines.join('\n'));
  assert.equal(ok.lines.length, 4);
  const plain = run([...args, '--only', '*.zip'], rel);
  assert.equal(plain.code, 1);
  assert.ok(plain.lines.some((l) => /^missing\s+hieroxide-0\.2\.5-x86_64-pc-windows-msvc\.zip.*not in local/.test(l)));
});
