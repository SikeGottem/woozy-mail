// @vitest-environment node
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  computeTodoBarBounds,
  DEFAULT_TODOBAR_SHORTCUT,
  loadTodoBarPrefs,
  saveTodoBarPrefs,
  TODOBAR_EDGE_INSET,
  TODOBAR_PANEL_HEIGHT,
  TODOBAR_PANEL_WIDTH,
  TODOBAR_PILL_HEIGHT,
  TODOBAR_PILL_WIDTH,
  TodoBarWindowManager,
} from '../todoBarWindow';
import type { TodoBarState } from '../ipcTypes';

describe('computeTodoBarBounds', () => {
  const workArea = { x: 0, y: 0, width: 1920, height: 1040 };

  it('anchors compact 48px pill at top-center and top-right', () => {
    const topCenter = computeTodoBarBounds(workArea, false, 'top-center');
    expect(topCenter).toEqual({
      x: Math.round((1920 - TODOBAR_PILL_WIDTH) / 2),
      y: TODOBAR_EDGE_INSET,
      width: TODOBAR_PILL_WIDTH,
      height: TODOBAR_PILL_HEIGHT,
    });

    const topRight = computeTodoBarBounds(workArea, false, 'top-right');
    expect(topRight).toEqual({
      x: 1920 - TODOBAR_PILL_WIDTH - TODOBAR_EDGE_INSET,
      y: TODOBAR_EDGE_INSET,
      width: TODOBAR_PILL_WIDTH,
      height: TODOBAR_PILL_HEIGHT,
    });
  });

  it('expands to 440x580 panel while keeping anchor edge aligned', () => {
    const topRight = computeTodoBarBounds(workArea, true, 'top-right');
    expect(topRight).toEqual({
      x: 1920 - TODOBAR_PANEL_WIDTH - TODOBAR_EDGE_INSET,
      y: TODOBAR_EDGE_INSET,
      width: TODOBAR_PANEL_WIDTH,
      height: TODOBAR_PANEL_HEIGHT,
    });

    const bottomLeft = computeTodoBarBounds(workArea, true, 'bottom-left');
    expect(bottomLeft).toEqual({
      x: TODOBAR_EDGE_INSET,
      y: 1040 - TODOBAR_PANEL_HEIGHT - TODOBAR_EDGE_INSET,
      width: TODOBAR_PANEL_WIDTH,
      height: TODOBAR_PANEL_HEIGHT,
    });
  });

  it('handles negative-origin monitors and clamps height on compact displays', () => {
    const leftMonitor = { x: -1280, y: 0, width: 1280, height: 500 };
    const panel = computeTodoBarBounds(leftMonitor, true, 'top-center');
    expect(panel.x).toBe(-1280 + Math.round((1280 - TODOBAR_PANEL_WIDTH) / 2));
    expect(panel.y).toBe(TODOBAR_EDGE_INSET);
    expect(panel.width).toBe(TODOBAR_PANEL_WIDTH);
    expect(panel.height).toBe(500 - TODOBAR_EDGE_INSET * 2);
  });
});

describe('To-Do Bar preferences persistence', () => {
  it('returns safe defaults when missing or corrupted and round-trips saved prefs', async () => {
    const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'woozy-todobar-'));
    const prefsFile = path.join(tmpDir, 'todobar-prefs.json');
    try {
      expect(loadTodoBarPrefs(prefsFile)).toEqual({
        visible: true,
        anchor: 'top-center',
        shortcut: DEFAULT_TODOBAR_SHORTCUT,
      });

      saveTodoBarPrefs(prefsFile, {
        visible: false,
        anchor: 'top-right',
        shortcut: 'Ctrl+Alt+Space',
      });
      expect(loadTodoBarPrefs(prefsFile)).toEqual({
        visible: false,
        anchor: 'top-right',
        shortcut: 'Ctrl+Alt+Space',
      });

      // Corrupt JSON falls back cleanly
      await fs.writeFile(prefsFile, '{invalid-json', 'utf8');
      expect(loadTodoBarPrefs(prefsFile).shortcut).toBe(DEFAULT_TODOBAR_SHORTCUT);
    } finally {
      await fs.rm(tmpDir, { recursive: true, force: true });
    }
  });

  it('notifies onStateChange listeners so Main Window stays synced on anchor and hide changes', async () => {
    const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'woozy-todobar-sync-'));
    const prefsFile = path.join(tmpDir, 'todobar-prefs.json');
    try {
      const states: TodoBarState[] = [];
      const mgr = new TodoBarWindowManager({
        preloadPath: '/tmp/preload.js',
        prefsFilePath: prefsFile,
        distHtmlPath: '/tmp/todobar.html',
        onStateChange: (s) => states.push(s),
      });

      await mgr.setAnchor('bottom-right');
      await mgr.hide();

      expect(states.length).toBeGreaterThanOrEqual(2);
      expect(states[0].anchor).toBe('bottom-right');
      expect(states[states.length - 1].visible).toBe(false);
    } finally {
      await fs.rm(tmpDir, { recursive: true, force: true });
    }
  });
});
