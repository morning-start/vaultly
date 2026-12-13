import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();
const args = process.argv.slice(2);
const explicit = args.indexOf('--file') >= 0 ? args[args.indexOf('--file') + 1] : null;
const defaultFile = 'docs/design/07-封闭集.md';
const codeRe = /^\| `([A-Za-z][A-Za-z0-9_]*)` \|/gm;
const searchDirs = ['lib', 'packages', 'test', 'docs/design', 'docs/caption'];

function walk(dir, out) {
  if (!fs.existsSync(dir)) return out;
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.name === '.dart_tool' || e.name === 'build' || e.name === '.git') continue;
    const full = path.join(dir, e.name);
    if (e.isDirectory()) walk(full, out);
    else if (/\.(dart|md|mjs|yaml|yml)$/.test(e.name)) out.push(full);
  }
  return out;
}

function check(relFile) {
  const target = path.join(root, relFile);
  if (!fs.existsSync(target)) { console.log('FAIL 目录不存在: ' + relFile); return 1; }
  const text = fs.readFileSync(target, 'utf8');
  const codes = [...text.matchAll(codeRe)].map((m) => m[1]);
  const dup = codes.filter((c, i) => codes.indexOf(c) !== i);
  const corpus = searchDirs.flatMap((d) => walk(path.join(root, d), []))
    .filter((f) => path.resolve(f) !== path.resolve(target));
  const missing = [...new Set(codes)].filter((code) => !corpus.some((f) => fs.readFileSync(f, 'utf8').includes(code)));
  console.log('目录 ' + relFile + '：登记 ' + codes.length + ' 个码（去重 ' + new Set(codes).size + '）');
  let failed = false;
  if (dup.length) { console.log('FAIL 重复登记: ' + dup.join(', ')); failed = true; }
  if (missing.length) { console.log('FAIL 只在目录里出现、代码/设计文都没有: ' + missing.join(', ')); failed = true; }
  if (!failed) console.log('OK: 每个码都有本目录之外的出处');
  return failed ? 1 : 0;
}

if (args.includes('--self-test')) {
  const rel = 'docs/design/__gate_bad_codes.md';
  const tmp = path.join(root, rel);
  const ghost = 'GHOST_' + Math.random().toString(36).slice(2, 10).toUpperCase();
  fs.writeFileSync(tmp, '| `' + ghost + '` | 凭空登记 |\n| `' + ghost + '` | 同文件重名 |\n', 'utf8');
  const code = check(rel);
  fs.unlinkSync(tmp);
  const ok = code === 1;
  console.log(ok ? 'SELF-TEST OK: 凭空登记与重名都被拦下（exit 1）' : 'SELF-TEST FAILED: 坏目录没被拦下');
  process.exit(ok ? 0 : 2);
}

process.exit(check(explicit || defaultFile));