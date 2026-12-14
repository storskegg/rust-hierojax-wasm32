#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-only
// Compares the sha256 of release files, to check before tagging that a local build and CI's draft agree, and
// after tagging that the tag's draft and the dry run agree. Nothing is downloaded: a release's digests are the
// `.digest` fields (`sha256:<hex>`) that `gh api` reports for its assets.
//
//   node tools/compare-release.mjs --sums <SHA256SUMS> [--files <list>] [--only <globs>]
//   node tools/compare-release.mjs --release <tag> [--files <list>] [--only <globs>]
//   node tools/compare-release.mjs --release <tagA> --against <tagB> [--only <globs>]
//
//   --sums      local files against a SHA256SUMS file.
//   --release   local files against the assets of the release or draft with this `tag_name` (a dry run's draft
//               is `dryrun-v<version>-<run id>`). With --against: the assets of two releases against each other.
//   --files     the local files: comma-separated paths or globs (`*`, `?`, `[0-9]` in the file name). Default
//               `dist/*.zip`. Not used with --against.
//   --only      keep only the files whose name matches one of these globs (comma-separated), on both sides. A release
//               draft also has the Windows CLI zip, so the web zips are `hierojax-compat-*.zip,hieroxide-js-*.zip`.
//
// One line per file: match, MISMATCH, or missing on one side. Exit 0 when every file compared matches, 1 when
// any file differs or is missing from either side, 2 for bad arguments, a bad SHA256SUMS line, or a gh failure.
// The repository is always storskegg/rust-hierojax-wasm32; gh's default repository is upstream's here.
import { execFileSync } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { parseArgs } from 'node:util';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const REPO = 'storskegg/rust-hierojax-wasm32';

export class UsageError extends Error {}

export function globToRegExp(glob) {
  let re = '';
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    if (c === '*') re += '.*';
    else if (c === '?') re += '.';
    else if (c === '[' && glob.indexOf(']', i + 2) > 0) {
      const end = glob.indexOf(']', i + 2);
      re += `[${glob.slice(i + 1, end).replace(/\\/g, '\\\\')}]`;
      i = end;
    } else re += c.replace(/[.+^${}()|[\]\\]/g, '\\$&');
  }
  return new RegExp(`^${re}$`);
}

// Local files from a comma-separated list of paths and globs (the glob is in the file name only).
export function localFiles(list, cwd = ROOT) {
  const out = new Map();
  for (const item of list.split(',').map((s) => s.trim()).filter(Boolean)) {
    const full = path.resolve(cwd, item);
    const dir = path.dirname(full);
    const re = globToRegExp(path.basename(full));
    const names = fs.existsSync(dir) ? fs.readdirSync(dir).filter((n) => re.test(n)) : [];
    for (const n of names) if (fs.statSync(path.join(dir, n)).isFile()) out.set(n, path.join(dir, n));
    // An exact path that does not exist is a file to compare that is missing, not a pattern with no match.
    if (!names.length && !/[*?[]/.test(path.basename(full))) out.set(path.basename(full), full);
  }
  return out;
}

export function sha256File(file) {
  return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

// name -> hex (lower case) for the local files; null for a path that does not exist.
export function hashLocal(files) {
  return new Map([...files].map(([name, file]) => [name, fs.existsSync(file) ? sha256File(file) : null]));
}

export function parseSums(text, label = 'SHA256SUMS') {
  const out = new Map();
  text.split(/\r?\n/).forEach((line, i) => {
    if (!line.trim()) return;
    const m = /^([0-9a-fA-F]{64}) [ *]([^/\\\0]+)$/.exec(line);
    if (!m) throw new UsageError(`${label}:${i + 1}: not a "<64 hex digits>  <file name>" line: ${JSON.stringify(line)}`);
    if (out.has(m[2])) throw new UsageError(`${label}:${i + 1}: ${m[2]} is listed twice`);
    out.set(m[2], m[1].toLowerCase());
  });
  return out;
}

// All releases and drafts as [{ tag_name, draft, assets: [{ name, digest }] }].
export function ghReleases() {
  const jq = '.[] | {tag_name, draft, assets: [.assets[] | {name, digest}]}';
  let out;
  try {
    out = execFileSync('gh', ['api', '--paginate', `repos/${REPO}/releases?per_page=100`, '--jq', jq], {
      encoding: 'utf8',
      maxBuffer: 64 << 20,
    });
  } catch (e) {
    throw new UsageError(`gh api repos/${REPO}/releases failed: ${String(e.stderr || e.message).trim()}`);
  }
  return out.split('\n').filter(Boolean).map((l) => JSON.parse(l));
}

// name -> hex of the assets of the release (or draft) with this tag_name.
export function releaseDigests(releases, tag) {
  const found = releases.filter((r) => r.tag_name === tag);
  if (found.length !== 1) throw new UsageError(`${found.length} releases or drafts with tag_name ${tag} in ${REPO}, need exactly one`);
  const out = new Map();
  for (const a of found[0].assets) {
    const m = /^sha256:([0-9a-fA-F]{64})$/.exec(a.digest ?? '');
    out.set(a.name, m ? m[1].toLowerCase() : null);
  }
  return out;
}

// Compares two name -> hex maps. A null hex is a file with no digest, which never matches. Returns the lines
// and whether everything matched.
export function compare(left, right, leftLabel, rightLabel, only) {
  const keep = only ? only.split(',').map((g) => globToRegExp(g.trim())) : null;
  const names = [...new Set([...left.keys(), ...right.keys()])].filter((n) => !keep || keep.some((re) => re.test(n))).sort();
  const lines = [];
  let ok = names.length > 0;
  for (const n of names) {
    const a = left.get(n);
    const b = right.get(n);
    if (!left.has(n)) lines.push(`missing   ${n}  (not in ${leftLabel})`);
    else if (!right.has(n)) lines.push(`missing   ${n}  (not in ${rightLabel})`);
    else if (a !== null && a === b) {
      lines.push(`match     ${n}  ${a}`);
      continue;
    } else lines.push(`MISMATCH  ${n}  ${leftLabel}=${a ?? 'no file or digest'}  ${rightLabel}=${b ?? 'no file or digest'}`);
    ok = false;
  }
  if (!names.length) lines.push('no files to compare');
  return { lines, ok };
}

const HELP = `usage: node tools/compare-release.mjs --sums <file> | --release <tag> [--against <tag>] [--files <list>] [--only <globs>]`;

// Returns the exit code; `io.releases()` and `io.out` can be replaced (the tests do).
export function main(argv, io = {}) {
  const out = io.out ?? ((s) => console.log(s));
  const err = io.err ?? ((s) => console.error(s));
  const cwd = io.cwd ?? ROOT;
  try {
    const { values } = parseArgs({
      args: argv,
      strict: true,
      options: {
        sums: { type: 'string' },
        release: { type: 'string' },
        against: { type: 'string' },
        files: { type: 'string' },
        only: { type: 'string' },
        help: { type: 'boolean', short: 'h' },
      },
    });
    if (values.help) {
      out(HELP);
      return 0;
    }
    if (!!values.sums === !!values.release) throw new UsageError(`give exactly one of --sums and --release\n${HELP}`);
    if (values.against && !values.release) throw new UsageError('--against needs --release');
    if (values.against && values.files) throw new UsageError('--files is not used with --against');
    const releases = io.releases ?? ghReleases;
    let left, right, leftLabel, rightLabel;
    if (values.against) {
      const all = releases();
      left = releaseDigests(all, values.release);
      right = releaseDigests(all, values.against);
      [leftLabel, rightLabel] = [values.release, values.against];
    } else {
      left = hashLocal(localFiles(values.files ?? 'dist/*.zip', cwd));
      leftLabel = 'local';
      if (values.sums) {
        right = parseSums(fs.readFileSync(path.resolve(cwd, values.sums), 'utf8'), values.sums);
        rightLabel = 'sums';
      } else {
        right = releaseDigests(releases(), values.release);
        rightLabel = values.release;
      }
    }
    const { lines, ok } = compare(left, right, leftLabel, rightLabel, values.only);
    for (const l of lines) out(l);
    return ok ? 0 : 1;
  } catch (e) {
    if (e instanceof UsageError || e.code === 'ERR_PARSE_ARGS_UNKNOWN_OPTION' || e.code?.startsWith('ERR_PARSE_ARGS') || e.code === 'ENOENT') {
      err(`compare-release: ${e.message}`);
      return 2;
    }
    throw e;
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  process.exitCode = main(process.argv.slice(2));
}
