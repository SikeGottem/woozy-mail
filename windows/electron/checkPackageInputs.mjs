/**
 * Pre-package verification guard run before `electron-builder` to fail fast if
 * native icon assets, compiled Electron/Vite outputs, or the bundled Windows
 * `WoozyMailBridge.exe` binary are missing or malformed.
 */

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const windowsDir = path.resolve(__dirname, '..');
const requireBridge = process.argv.includes('--require-bridge');

const errors = [];

function checkNonEmptyFile(relPath, label) {
  const fullPath = path.join(windowsDir, relPath);
  try {
    const stat = fs.statSync(fullPath);
    if (!stat.isFile() || stat.size === 0) {
      errors.push(`${label} is missing or empty: ${relPath}`);
      return null;
    }
    return fullPath;
  } catch {
    errors.push(`${label} not found: ${relPath}`);
    return null;
  }
}

// 1. Native icon assets
const icoPath = checkNonEmptyFile('resources/icon.ico', 'Windows multi-size icon');
const iconPngPath = checkNonEmptyFile('resources/icon.png', '256px window/notification PNG icon');
const trayPngPath = checkNonEmptyFile('resources/tray-icon.png', '32px tray PNG icon');

if (icoPath) {
  const buf = fs.readFileSync(icoPath);
  const validHeader =
    buf.length >= 22 &&
    buf.readUInt16LE(0) === 0 &&
    buf.readUInt16LE(2) === 1 &&
    buf.readUInt16LE(4) >= 1;
  if (!validHeader) {
    errors.push('resources/icon.ico does not have a valid Windows ICO header.');
  }
}

for (const [pngPath, rel] of [
  [iconPngPath, 'resources/icon.png'],
  [trayPngPath, 'resources/tray-icon.png'],
]) {
  if (!pngPath) continue;
  const buf = fs.readFileSync(pngPath);
  const pngMagic = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  if (buf.length < 8 || !buf.subarray(0, 8).equals(pngMagic)) {
    errors.push(`${rel} does not have a valid PNG signature.`);
  }
}

// 2. Compiled renderer & Electron bundles
checkNonEmptyFile('dist/index.html', 'Compiled main renderer HTML');
checkNonEmptyFile('dist/todobar.html', 'Compiled To-Do Bar renderer HTML');
checkNonEmptyFile('dist-electron/main.js', 'Compiled Electron main bundle');
checkNonEmptyFile('dist-electron/preload.js', 'Compiled Electron preload bundle');

// 3. Bundled native Swift bridge binary (required when packaging Windows installers)
if (requireBridge) {
  checkNonEmptyFile(
    'resources/bin/WoozyMailBridge.exe',
    'Bundled Windows WoozyMailBridge.exe (run Scripts/build-windows.ps1 first)'
  );
}

if (errors.length > 0) {
  console.error('[verify:package-inputs] Packaging pre-flight failed:');
  for (const err of errors) {
    console.error(`  - ${err}`);
  }
  process.exit(1);
}

console.log(
  `[verify:package-inputs] OK (icons, dist, dist-electron${requireBridge ? ', resources/bin/WoozyMailBridge.exe' : ''})`
);
