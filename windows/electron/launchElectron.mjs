/**
 * Cross-platform Electron dev launcher that strips `ELECTRON_RUN_AS_NODE`
 * (commonly inherited from VS Code / Cursor / IDE integrated terminals) before
 * spawning the local Electron binary with an explicit argument array.
 */

import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const windowsDir = path.resolve(__dirname, '..');

const electronBinary = require('electron');
if (typeof electronBinary !== 'string' || electronBinary.length === 0) {
  console.error('[Woozy Mail] Could not resolve local Electron binary.');
  process.exit(1);
}

const childEnv = { ...process.env };
delete childEnv.ELECTRON_RUN_AS_NODE;

// Strictly argument-array spawn (zero shell strings per CONTRACT.md / SECURITY.md).
const child = spawn(electronBinary, ['.', ...process.argv.slice(2)], {
  cwd: windowsDir,
  env: childEnv,
  stdio: 'inherit',
});

const forwardSignal = (signal) => {
  if (!child.killed && child.exitCode === null) {
    try {
      child.kill(signal);
    } catch {
      // Ignore if child already exited
    }
  }
};

process.on('SIGINT', () => forwardSignal('SIGINT'));
process.on('SIGTERM', () => forwardSignal('SIGTERM'));

child.on('error', (err) => {
  console.error(`[Woozy Mail] Failed to launch Electron: ${err.message}`);
  process.exit(1);
});

child.on('exit', (code, signal) => {
  if (signal) {
    process.exit(1);
  }
  process.exit(code ?? 0);
});
