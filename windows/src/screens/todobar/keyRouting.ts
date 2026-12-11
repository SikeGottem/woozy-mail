// Pure keyboard routing engine for the Floating Woozy To-Do Bar (port of Sources/WoozyTodoCore/KeyRouting.swift — T-5).

export interface KeyEventLike {
  readonly key: string;
  readonly code?: string;
  readonly ctrlKey?: boolean;
  readonly metaKey?: boolean;
  readonly altKey?: boolean;
  readonly shiftKey?: boolean;
}

export interface KeyRoutingState {
  readonly expanded: boolean;
  readonly pinned: boolean;
  readonly activeTab: 'tasks' | 'journal';
  readonly captureFocused: boolean;
  readonly captureText: string;
  readonly inOtherInput: boolean;
  readonly focusedTaskId: number | null;
  readonly focusedTaskLane: 'today' | 'later' | null;
  readonly visibleTaskIds: readonly number[];
  readonly hasUndo: boolean;
  readonly configuredShortcut: string;
}

export type KeyRoutingAction =
  | { readonly kind: 'none' }
  | { readonly kind: 'toggleExpanded' }
  | { readonly kind: 'collapse' }
  | { readonly kind: 'clearCapture' }
  | { readonly kind: 'focusCapture'; readonly insertChar?: string }
  | { readonly kind: 'focusRow'; readonly taskId: number }
  | { readonly kind: 'completeFocusedRow'; readonly taskId: number }
  | { readonly kind: 'moveFocusedRowToToday'; readonly taskId: number }
  | { readonly kind: 'nestFocusedRow'; readonly taskId: number }
  | { readonly kind: 'unnestFocusedRow'; readonly taskId: number }
  | { readonly kind: 'undo' };

export type StickyKeyAction =
  | { readonly kind: 'none' }
  | { readonly kind: 'returnToCapture' }
  | { readonly kind: 'promoteLine' }
  | { readonly kind: 'stepDay'; readonly delta: -1 | 1 };

/**
 * Checks if a DOM key event matches the user's configured Electron accelerator string
 * (e.g. "Alt+Space", "Control+Alt+Space"). Returns false when shortcut is disabled ("").
 */
export function matchesConfiguredShortcut(
  event: KeyEventLike,
  configuredShortcut: string
): boolean {
  const trimmed = configuredShortcut.trim();
  if (!trimmed || trimmed.toLowerCase() === 'off') return false;
  const parts = trimmed
    .split('+')
    .map((p) => p.trim().toLowerCase())
    .filter(Boolean);
  if (parts.length === 0) return false;

  const needCtrl = parts.includes('ctrl') || parts.includes('control') || parts.includes('commandorcontrol');
  const needMeta = parts.includes('cmd') || parts.includes('command') || parts.includes('super');
  const needAlt = parts.includes('alt') || parts.includes('option');
  const needShift = parts.includes('shift');
  const keyPart = parts.find(
    (p) =>
      p !== 'ctrl' &&
      p !== 'control' &&
      p !== 'commandorcontrol' &&
      p !== 'cmd' &&
      p !== 'command' &&
      p !== 'super' &&
      p !== 'alt' &&
      p !== 'option' &&
      p !== 'shift'
  );
  if (!keyPart) return false;

  const hasCtrl = Boolean(event.ctrlKey);
  const hasMeta = Boolean(event.metaKey);
  const hasAlt = Boolean(event.altKey);
  const hasShift = Boolean(event.shiftKey);

  if (needCtrl !== hasCtrl || needMeta !== hasMeta || needAlt !== hasAlt || needShift !== hasShift) {
    return false;
  }

  if (keyPart === 'space') {
    return event.code === 'Space' || event.key === ' ';
  }
  return event.key.toLowerCase() === keyPart;
}

/**
 * Moves cursor index along a flat list of visible task IDs.
 * Pressing ArrowUp on index 0 returns `null` (signal to return focus to capture input).
 */
export function moveCursor(
  visibleTaskIds: readonly number[],
  currentTaskId: number | null,
  direction: 1 | -1
): number | null {
  if (visibleTaskIds.length === 0) return null;
  if (currentTaskId === null) {
    return direction > 0 ? visibleTaskIds[0] : visibleTaskIds[visibleTaskIds.length - 1];
  }
  const idx = visibleTaskIds.indexOf(currentTaskId);
  if (idx === -1) {
    return direction > 0 ? visibleTaskIds[0] : visibleTaskIds[visibleTaskIds.length - 1];
  }
  if (direction === -1 && idx === 0) {
    return null;
  }
  const nextIdx = Math.min(visibleTaskIds.length - 1, Math.max(0, idx + direction));
  return visibleTaskIds[nextIdx];
}

/**
 * Central deterministic key router for TodoBarApp (T-5).
 */
export function routeKey(event: KeyEventLike, state: KeyRoutingState): KeyRoutingAction {
  // Honor user's configured shortcut only (never hijack Alt+Space when rebound/disabled)
  if (matchesConfiguredShortcut(event, state.configuredShortcut)) {
    return { kind: 'toggleExpanded' };
  }

  if (!state.expanded) return { kind: 'none' };

  const mod = Boolean(event.ctrlKey || event.metaKey);
  const lower = event.key.toLowerCase();

  // Ctrl+W closes/collapses panel
  if (mod && !event.altKey && lower === 'w') {
    return { kind: 'collapse' };
  }

  // Ctrl+Z triggers undo even when capture input is focused as long as capture is empty!
  if (
    mod &&
    !event.altKey &&
    !event.shiftKey &&
    lower === 'z' &&
    state.hasUndo &&
    (!state.inOtherInput || (state.captureFocused && state.captureText.length === 0))
  ) {
    return { kind: 'undo' };
  }

  // Escape hierarchy: clear non-empty capture -> return from row to capture / collapse if unpinned
  if (event.key === 'Escape') {
    if (state.captureFocused && state.captureText.length > 0) {
      return { kind: 'clearCapture' };
    }
    if (!state.pinned) {
      return { kind: 'collapse' };
    }
    if (state.focusedTaskId !== null) {
      return { kind: 'focusCapture' };
    }
    return { kind: 'none' };
  }

  if (state.activeTab !== 'tasks' || state.inOtherInput) {
    return { kind: 'none' };
  }

  const canNavigateList =
    !state.captureFocused || state.captureText.length === 0;

  if (canNavigateList && (event.key === 'ArrowDown' || event.key === 'ArrowUp')) {
    if (state.visibleTaskIds.length === 0) return { kind: 'none' };
    const delta: 1 | -1 = event.key === 'ArrowDown' ? 1 : -1;
    const next = moveCursor(state.visibleTaskIds, state.focusedTaskId, delta);
    if (next === null) {
      return { kind: 'focusCapture' };
    }
    return { kind: 'focusRow', taskId: next };
  }

  // Enter when a row is focused (capture is NOT actively holding text)
  if (event.key === 'Enter' && !mod && !event.altKey) {
    if (state.focusedTaskId !== null && !state.captureFocused) {
      if (state.focusedTaskLane === 'later') {
        return { kind: 'moveFocusedRowToToday', taskId: state.focusedTaskId };
      }
      return { kind: 'completeFocusedRow', taskId: state.focusedTaskId };
    }
    // Enter on empty capture with no row focused collapses when unpinned
    if (
      state.captureFocused &&
      state.captureText.trim().length === 0 &&
      state.focusedTaskId === null &&
      !state.pinned
    ) {
      return { kind: 'collapse' };
    }
  }

  // Tab / Shift+Tab nests / un-nests focused row
  if (event.key === 'Tab' && state.focusedTaskId !== null && !state.captureFocused) {
    return event.shiftKey
      ? { kind: 'unnestFocusedRow', taskId: state.focusedTaskId }
      : { kind: 'nestFocusedRow', taskId: state.focusedTaskId };
  }

  // Typing a printable character while a row is focused jumps right back into capture
  if (
    state.focusedTaskId !== null &&
    !state.captureFocused &&
    !mod &&
    !event.altKey &&
    event.key.length === 1
  ) {
    return { kind: 'focusCapture', insertChar: event.key };
  }

  return { kind: 'none' };
}

/**
 * Sticky Journal textarea key router (`Esc` returns to capture, `Ctrl+Enter` promotes line, `Ctrl+[/]` steps day).
 */
export function routeStickyKey(
  event: KeyEventLike,
  opts: { isToday: boolean; canPromote: boolean }
): StickyKeyAction {
  const mod = Boolean(event.ctrlKey || event.metaKey);
  if (event.key === 'Escape') {
    return { kind: 'returnToCapture' };
  }
  if (mod && event.key === 'Enter' && opts.isToday && opts.canPromote) {
    return { kind: 'promoteLine' };
  }
  if (mod && event.key === '[') {
    return { kind: 'stepDay', delta: -1 };
  }
  if (mod && event.key === ']') {
    return { kind: 'stepDay', delta: 1 };
  }
  return { kind: 'none' };
}

/**
 * Context-sensitive footer hint string matching macOS KeyRouting.swift.
 */
export function hintText(state: {
  focusedTaskId: number | null;
  focusedTaskLane: 'today' | 'later' | null;
  hasUndo: boolean;
  captureText: string;
}): string {
  if (state.captureText.trim().length > 0) {
    return 'Enter add · Shift+Enter note · Esc clear';
  }
  if (state.focusedTaskId !== null) {
    return state.focusedTaskLane === 'later'
      ? 'Enter move to Today · Tab nest · ↑ capture'
      : 'Enter complete · Tab nest · ↑ capture';
  }
  if (state.hasUndo) {
    return 'Ctrl+Z undo · ↓ navigate · Drag to nest';
  }
  return '↓ navigate · Drag task onto another to nest · Tab / Shift+Tab';
}
