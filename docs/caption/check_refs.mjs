import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();
const designDir = path.join(root, 'docs', 'design');
const captionDir = path.join(root, 'docs', 'caption');
const dirs = [designDir, captionDir];
const allowFile = path.join(captionDir, 'check_refs.allow');

const fileRe = /`([A-Za-z0-9_.\-\/\.]{3,}?\.(?:dart|md|mjs|js|xml|yaml|yml|json|kt))(?:[:：](\d+))?`/g;
const crossRe = /`(\d{2}-[^`\s]+?\.md)`/g;

const searchRoots = ['lib', 'packages', 'test', 'docs', 'android', 'ios'].map((d) => path.join(root, d));

function walk(dir, out) {
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.name === '.dart_tool' || entry.name === 'build' || entry.name === '.git') continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, out);
    else out.push(full);
  }
  return out;
}

let allFiles = null;
function filesByBasename() {
  if (!allFiles) {
    allFiles = new Map();
    for (const r of searchRoots) {
      for (const f of walk(r, [])) {
        const b = path.basename(f);
        const list = allFiles.get(b) || [];
        list.push(f);
        allFiles.set(b, list);
      }
    }
  }
  return allFiles;
}

function allowlist() {
  if (!fs.existsSync(allowFile)) return [];
  return fs.readFileSync(allowFile, 'utf8')
    .split(/\r?\n/)
    .map((l) => l.replace(/#.*$/, '').trim())
    .filter((l) => l.length > 0);
}

function planned(token, allow) {
  return allow.some((a) => (a.endsWith('*') ? token.startsWith(a.slice(0, -1)) : a === token));
}

function mdFiles(dir) {
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir).filter((f) => f.endsWith('.md')).map((f) => path.join(dir, f));
}

function lineCount(file) {
  return fs.readFileSync(file, 'utf8').split(/\r?\n/).length;
}

function check() {
  const allow = allowlist();
  const failures = [];
  const files = dirs.flatMap(mdFiles);
  let refs = 0;
  let crossRefs = 0;
  let skipped = 0;
  for (const file of files) {
    const rel = path.relative(root, file).split(path.sep).join('/');
    const text = fs.readFileSync(file, 'utf8');
    for (const m of text.matchAll(fileRe)) {
      const token = m[1];
      if (token.startsWith('http')) continue;
      refs += 1;
      if (planned(token, allow)) { skipped += 1; continue; }
      let abs;
      if (token.includes('/')) {
        abs = path.join(root, token.replaceAll('/', path.sep));
        if (!fs.existsSync(abs)) abs = null;
      } else if (fs.existsSync(path.join(root, token))) {
        abs = path.join(root, token);
      } else {
        const hits = filesByBasename().get(token) || [];
        if (hits.length === 1) abs = hits[0];
        else if (hits.length > 1) {
          failures.push(rel + ' -> ' + token + ' : 同名文件 ' + hits.length + ' 个，无法唯一定位');
          continue;
        }
      }
      if (!abs) { failures.push(rel + ' -> ' + token + ' : 文件不存在（且不在 check_refs.allow 里）'); continue; }
      if (m[2]) {
        const line = Number(m[2]);
        const total = lineCount(abs);
        if (!Number.isFinite(line) || line < 1 || line > total) {
          failures.push(rel + ' -> ' + token + ':' + line + ' : 行号越界（文件共 ' + total + ' 行）');
        }
      }
    }
    for (const m of text.matchAll(crossRe)) {
      const name = m[1];
      if (path.basename(file) === name) continue;
      crossRefs += 1;
      if (planned(name, allow)) { skipped += 1; continue; }
      if (!fs.existsSync(path.join(designDir, name))) {
        failures.push(rel + ' -> ' + name + ' : 编号引用指向的文档不存在');
      }
    }
  }
  console.log('扫描 ' + files.length + ' 份文档：路径引用 ' + refs + ' 条（计划中/外部 ' + skipped + ' 条已豁免），编号引用 ' + crossRefs + ' 条');
  if (failures.length === 0) { console.log('OK: 0 条失效引用'); return 0; }
  for (const f of failures) console.log('FAIL ' + f);
  console.log('合计 ' + failures.length + ' 条失效引用');
  return 1;
}

if (process.argv.includes('--self-test')) {
  const bad = path.join(designDir, '__gate_bad_ref.md');
  fs.writeFileSync(bad, '见 `lib/definitely/not/here.dart:12` 与 `09-不存在的文档.md`。\n', 'utf8');
  const code = check();
  fs.unlinkSync(bad);
  const ok = code === 1;
  console.log(ok ? 'SELF-TEST OK: 坏引用被拦下（exit 1）' : 'SELF-TEST FAILED: 坏引用没被拦下');
  process.exit(ok ? 0 : 2);
}

process.exit(check());