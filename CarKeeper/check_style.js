const fs = require('fs');
const path = require('path');

const repoRoot = path.resolve(__dirname, '..');
const sourceRoot = path.resolve(repoRoot, 'CarKeeper');
const skipDirs = new Set([
  '.build',
  'DerivedData',
  'CarKeeper.xcodeproj',
  '.pytest_cache',
  '__pycache__',
]);

function walk(dir, out) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (skipDirs.has(entry.name)) continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, out);
    else if (entry.name.endsWith('.swift')) out.push(full);
  }
}

// Swift-aware line scanner: tracks `/* */` (nesting) and `"""` multiline strings.
// 行尾空白与超长行只对「代码行」判定 —— 多行字符串里的空格是内容，
// 块注释里的排版也不该被风格门禁改写（2026-12 复核 cfg-6）。
function checkFile(fp) {
  const text = fs.readFileSync(fp, 'utf8');
  const lines = text.split('\n');
  const issues = [];
  let blockDepth = 0;
  let inMultiline = false;

  lines.forEach((line, i) => {
    const startsInCode = blockDepth === 0 && !inMultiline;
    const t = line.trim();
    if (startsInCode) {
      if (line.length > 120 && !t.startsWith('//') && !t.startsWith('*')) {
        issues.push({ line: i + 1, kind: 'line too long', detail: `${line.length} chars` });
      }
      if (line.length > 0 && /[ \t]+$/.test(line) && !t.startsWith('//') && !t.startsWith('*')) {
        issues.push({ line: i + 1, kind: 'trailing whitespace', detail: 'remove trailing spaces' });
      }
    }

    let j = 0;
    while (j < line.length) {
      if (inMultiline) {
        const end = line.indexOf('"""', j);
        if (end === -1) break;
        inMultiline = false;
        j = end + 3;
        continue;
      }
      if (blockDepth > 0) {
        const end = line.indexOf('*/', j);
        if (end === -1) break;
        blockDepth -= 1;
        j = end + 2;
        continue;
      }
      if (line.startsWith('//', j)) break;
      if (line.startsWith('/*', j)) {
        blockDepth += 1;
        j += 2;
        continue;
      }
      if (line.startsWith('"""', j)) {
        inMultiline = true;
        j += 3;
        continue;
      }
      if (line[j] === '"') {
        j += 1;
        while (j < line.length) {
          if (line[j] === '\\') { j += 2; continue; }
          if (line[j] === '"') { j += 1; break; }
          j += 1;
        }
        continue;
      }
      j += 1;
    }
  });
  if (!text.endsWith('\n')) {
    issues.push({ line: lines.length, kind: 'missing final newline', detail: 'add a newline at EOF' });
  }
  return issues;
}

let totalIssues = 0;
let missingDirs = 0;

if (!fs.existsSync(sourceRoot)) {
  console.error(`  ❌ 源码目录不存在: ${sourceRoot}`);
  missingDirs += 1;
} else {
  const files = [];
  walk(sourceRoot, files);
  for (const f of files) {
    const issues = checkFile(f);
    if (issues.length === 0) continue;
    console.log(`  ⚠️ ${path.relative(repoRoot, f)}`);
    console.log(`       ${issues.length} 个问题`);
    issues.slice(0, 5).forEach(i =>
      console.log(`       • L${i.line}: ${i.kind} (${i.detail})`)
    );
    if (issues.length > 5) console.log(`       ... 还有 ${issues.length - 5} 个`);
    totalIssues += issues.length;
  }
  console.log(`\n📁 扫描 ${files.length} 个 Swift 文件（CarKeeper/ 全树）`);
}

console.log(`\n📊 总计: ${totalIssues} 个问题`);

if (missingDirs > 0) {
  console.log(`\n❌ ${missingDirs} 个声明目录不存在 —— 检查范围被悄悄缩小了`);
  process.exitCode = 1;
} else if (totalIssues === 0) {
  console.log('\n🎉 所有文件通过风格检查！');
} else {
  process.exitCode = 1;
}
