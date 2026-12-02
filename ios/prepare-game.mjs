import {spawnSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {copyFileSync, cpSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {gzipSync} from 'node:zlib';

const ios = path.dirname(fileURLToPath(import.meta.url));
const root = path.dirname(ios);
const docs = path.join(root, 'docs');
const godot = process.env.GODOT || '/Applications/Godot.app/Contents/MacOS/Godot';
const config = readFileSync(path.join(ios, 'WordAction.xcconfig'), 'utf8');
const appName = config.match(/^INFOPLIST_KEY_CFBundleDisplayName[ \t]*=[ \t]*(.+)$/m)?.[1].trim();
if (!appName) throw Error('请在 WordAction.xcconfig 中设置 App 显示名称。');
const stage = mkdtempSync(path.join(ios, '.game-assets-'));
const work = mkdtempSync(path.join(tmpdir(), 'wordaction-export-'));

function run(binary, args, label) {
  const result = spawnSync(binary, args, {encoding: 'utf8', maxBuffer: 16 * 1024 * 1024});
  if (result.error) throw result.error;
  if (result.status !== 0 || /(?:Parse|SCRIPT) Error:/.test(result.stderr)) {
    throw Error(label + '\n' + result.stderr + '\n' + result.stdout.split('\n').slice(-15).join('\n'));
  }
  return result.stdout;
}

try {
  const version = run(godot, ['--version'], '无法检查 Godot 版本');
  if (!version.startsWith('4.5.1.stable')) throw Error('请使用与仓库 Web 引擎匹配的 Godot 4.5.1。');

  const project = path.join(root, 'godot');
  console.log('导入当前仓库的 Godot 资源…');
  run(godot, ['--headless', '--path', project, '--editor', '--import'], 'Godot 资源导入失败');
  const pack = path.join(work, 'index.pck');
  run(godot, ['--headless', '--path', project, '--export-pack', 'Web', pack], 'Godot 资源包导出失败');

  let html = readFileSync(path.join(docs, 'index.html'), 'utf8');
  const manifestPattern = /window\.WordAssetManifest=(\{.+?\});/;
  const manifest = JSON.parse(html.match(manifestPattern)[1]);
  const packed = readFileSync(pack);
  const compressed = gzipSync(packed);
  const assetName = 'data.' + createHash('sha256').update(compressed).digest('hex').slice(0, 16) + '.data';
  manifest['index.data'] = {file: assetName, bytes: compressed.length, rawBytes: packed.length, mime: 'application/octet-stream'};

  html = html.replace(manifestPattern, 'window.WordAssetManifest=' + JSON.stringify(manifest) + ';')
    .replace(/"index\.pck":\d+/, '"index.pck":' + packed.length)
    .replaceAll('刘晓艳行动', () => appName)
    .replace('</head>', () => '<script>window.WordActionTitle=' + JSON.stringify(appName) + ';</script></head>')
    .replace(/^  <div class="launch-credit">[\s\S]*?^  <\/div>\r?\n/m, '')
    .replace(/^.*\.launch-(?:credit|links).*\r?\n/gm, '')
    .replace('中考 · 高考 · 四级 · 六级 · 考研', '小学 · 中考 · 高考 · 四级 · 六级 · 考研')
    .replace('保存在当前浏览器', '保存在当前设备')
    .replace('下载游戏资源 ', '读取游戏资源 ')
    .replace("try{cache=await caches.open(cacheName);response=await cache.match(url);cached=!!response;}catch{/* Private mode / quota: network still works. */}", '')
    .replace('</style>', '#fullscreen,.landscape-start,#rotate{display:none!important}</style>');
  writeFileSync(path.join(stage, 'index.html'), html);
  writeFileSync(path.join(stage, assetName), compressed);
  for (const file of ['index.js', 'index.icon.png', 'index.audio.worklet.js', 'index.audio.position.worklet.js', manifest['index.wasm'].file]) {
    copyFileSync(path.join(docs, file), path.join(stage, file));
  }
  for (const folder of ['operator-art', 'licenses']) {
    cpSync(path.join(docs, folder), path.join(stage, folder), {recursive: true});
  }
  copyFileSync(path.join(root, 'COPYRIGHT.md'), path.join(stage, 'COPYRIGHT.md'));
  run(process.execPath, [path.join(root, 'web/build.mjs'), '--ios', stage], '学习引擎构建失败');

  const target = path.join(ios, 'GameAssets');
  rmSync(target, {recursive: true, force: true});
  renameSync(stage, target);
  console.log('iOS 游戏资源已准备完成，可以在 Xcode 中运行。');
} finally {
  rmSync(work, {recursive: true, force: true});
  rmSync(stage, {recursive: true, force: true});
}
