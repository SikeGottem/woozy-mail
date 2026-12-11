// Exact port of PaneMath and PaneStore from Sources/WoozyMail/PaneResize.swift (clamping, floors, ceilings, wide-mail/calendar/tasks widths, and persistence).
import type { PaneBoundary } from '../types/models';

export const PANE_BOUNDARIES: readonly PaneBoundary[] = [
  'mailList',
  'mailListWide',
  'todayStrip',
  'calendarColumn',
  'projects',
] as const;

export const PANE_WIDTHS_STORAGE_KEY = 'pane.widths';
export const PANE_HANDLE_HIT_PX = 16;
export const PANE_KEYBOARD_STEP_PX = 24;

/** Layout shell constants from RootView.swift and NavRail.swift. */
export const NAV_RAIL_WIDTH = 68;
export const COMPACT_WINDOW_BREAKPOINT = 760;
export const WIDE_ROOM_BREAKPOINT = 1100;
export const WIDE_WINDOW_BREAKPOINT = NAV_RAIL_WIDTH + WIDE_ROOM_BREAKPOINT; // 1168
export const CALENDAR_EMAIL_BESIDE_WIDTH = 448;

export type LayoutMode = 'compact' | 'standard' | 'wide';

export type StoredPaneWidths = Partial<Record<PaneBoundary, number>>;

export interface PaneRange {
  min: number;
  max: number;
}

export interface PaneWidthOptions {
  others?: number;
  eventStrip?: boolean;
  emailBeside?: boolean;
}

/** Never narrower than this: below it headers and filters clip. */
export function paneFloor(boundary: PaneBoundary): number {
  switch (boundary) {
    case 'mailList':
      return 340;
    case 'mailListWide':
      return 330;
    case 'todayStrip':
      return 180;
    case 'calendarColumn':
      return 300;
    case 'projects':
      return 290;
  }
}

/** Maximum share of available room width allowed for a boundary. */
export function paneCap(boundary: PaneBoundary, windowWidth: number): number {
  switch (boundary) {
    case 'mailList':
    case 'mailListWide':
      return windowWidth * 0.6;
    case 'todayStrip':
      return windowWidth * 0.5;
    case 'calendarColumn':
      return 520;
    case 'projects':
      return windowWidth * 0.5;
  }
}

/** Minimum width guaranteed for the sibling pane taking the remainder. */
export function paneRest(boundary: PaneBoundary, emailBeside = false): number {
  switch (boundary) {
    case 'mailList':
    case 'mailListWide':
    case 'todayStrip':
      return 380;
    case 'calendarColumn':
      return emailBeside ? 360 : 400;
    case 'projects':
      return 400;
  }
}

/** Accessible handle label. */
export function paneLabel(boundary: PaneBoundary): string {
  switch (boundary) {
    case 'mailList':
    case 'mailListWide':
      return 'Resize mail list';
    case 'todayStrip':
      return 'Resize today strip';
    case 'calendarColumn':
      return 'Resize calendar column';
    case 'projects':
      return 'Resize projects list';
  }
}

/** Drag direction multiplier: +1 widens when dragging right, -1 widens when dragging left (todayStrip). */
export function paneDirection(boundary: PaneBoundary): 1 | -1 {
  return boundary === 'todayStrip' ? -1 : 1;
}

/** Exact port of Swift `PaneMath`. */
export const PaneMath = {
  /** Computed width when no user-stored width is set for the boundary. */
  defaultWidth(
    boundary: PaneBoundary,
    windowWidth: number,
    options: Pick<PaneWidthOptions, 'eventStrip' | 'emailBeside'> = {}
  ): number {
    const eventStrip = options.eventStrip ?? false;
    const emailBeside = options.emailBeside ?? false;
    switch (boundary) {
      case 'mailList':
        return Math.min(440, Math.max(340, windowWidth * 0.34));
      case 'mailListWide':
        return Math.min(420, Math.max(330, windowWidth * 0.3));
      case 'todayStrip':
        return eventStrip ? 252 : 212;
      case 'calendarColumn':
        return emailBeside
          ? 300
          : Math.min(360, Math.max(300, windowWidth * 0.27));
      case 'projects':
        return Math.min(360, Math.max(290, windowWidth * 0.26));
    }
  },

  /** Allowed [min, max] range given the space already consumed by other fixed panes. Floor wins when cramped. */
  range(
    boundary: PaneBoundary,
    windowWidth: number,
    options: Pick<PaneWidthOptions, 'others' | 'emailBeside'> = {}
  ): PaneRange {
    const others = options.others ?? 0;
    const emailBeside = options.emailBeside ?? false;
    const floor = paneFloor(boundary);
    const room = windowWidth - others - paneRest(boundary, emailBeside);
    const max = Math.max(floor, Math.min(paneCap(boundary, windowWidth), room));
    return { min: floor, max };
  },

  /** Width in use: stored width clamped to range if present, otherwise defaultWidth. */
  width(
    boundary: PaneBoundary,
    windowWidth: number,
    stored: number | null | undefined,
    options: PaneWidthOptions = {}
  ): number {
    if (stored === null || stored === undefined || !Number.isFinite(stored)) {
      return PaneMath.defaultWidth(boundary, windowWidth, options);
    }
    const { min, max } = PaneMath.range(boundary, windowWidth, options);
    return Math.min(Math.max(stored, min), max);
  },

  /**
   * Wide Mail three-pane layout: Today strip keeps its width first as the window shrinks,
   * then the mail list gets clamped against the remainder.
   * When `hasStrip` is false ("Today beside mail" off), strip is 0 and list balances against reading pane alone.
   */
  wideMail(
    windowWidth: number,
    listStored: number | null | undefined,
    stripStored: number | null | undefined,
    eventStrip: boolean,
    hasStrip = true
  ): { list: number; strip: number } {
    if (!hasStrip) {
      return {
        list: PaneMath.width('mailListWide', windowWidth, listStored),
        strip: 0,
      };
    }
    const strip = PaneMath.width('todayStrip', windowWidth, stripStored, {
      others: paneFloor('mailListWide'),
      eventStrip,
    });
    const list = PaneMath.width('mailListWide', windowWidth, listStored, {
      others: strip,
    });
    return { list, strip };
  },

  /** Clamps a dragged width directly into a boundary's allowed range. */
  clamp(
    boundary: PaneBoundary,
    candidate: number,
    windowWidth: number,
    options: Pick<PaneWidthOptions, 'others' | 'emailBeside'> = {}
  ): number {
    const { min, max } = PaneMath.range(boundary, windowWidth, options);
    if (!Number.isFinite(candidate)) return min;
    return Math.min(Math.max(candidate, min), max);
  },

  /** Responsive shell mode from total window client width (matching RootView.swift). */
  layoutMode(totalWindowWidth: number): LayoutMode {
    if (totalWindowWidth < COMPACT_WINDOW_BREAKPOINT) return 'compact';
    const room = totalWindowWidth - NAV_RAIL_WIDTH;
    return room >= WIDE_ROOM_BREAKPOINT ? 'wide' : 'standard';
  },

  /** Computes all active pane widths for a given total window width and persisted overrides. */
  computeShellWidths(
    totalWindowWidth: number,
    stored: StoredPaneWidths,
    options: {
      hasTodayStrip?: boolean;
      eventStripOpen?: boolean;
      calendarEmailBeside?: boolean;
    } = {}
  ): {
    mode: LayoutMode;
    room: number;
    mailList: number;
    todayStrip: number;
    calendarColumn: number;
    calendarEmailBeside: number;
    projectsColumn: number;
  } {
    const mode = PaneMath.layoutMode(totalWindowWidth);
    const room =
      mode === 'compact'
        ? totalWindowWidth
        : Math.max(0, totalWindowWidth - NAV_RAIL_WIDTH);
    const hasTodayStrip = (options.hasTodayStrip ?? true) && mode === 'wide';
    const eventStripOpen = options.eventStripOpen ?? false;
    const showCalEmail = (options.calendarEmailBeside ?? false) && mode === 'wide';

    let mailList: number;
    let todayStrip: number;
    if (mode === 'wide') {
      const wide = PaneMath.wideMail(
        room,
        stored.mailListWide,
        stored.todayStrip,
        eventStripOpen,
        hasTodayStrip
      );
      mailList = wide.list;
      todayStrip = wide.strip;
    } else {
      mailList = PaneMath.width('mailList', room, stored.mailList);
      todayStrip = 0;
    }

    const calendarEmailBeside = showCalEmail ? CALENDAR_EMAIL_BESIDE_WIDTH : 0;
    const calendarColumn = PaneMath.width(
      'calendarColumn',
      room,
      stored.calendarColumn,
      {
        others: calendarEmailBeside,
        emailBeside: showCalEmail,
      }
    );
    const projectsColumn = PaneMath.width('projects', room, stored.projects);

    return {
      mode,
      room,
      mailList,
      todayStrip,
      calendarColumn,
      calendarEmailBeside,
      projectsColumn,
    };
  },
};

export interface StorageLike {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
}

function defaultStorage(): StorageLike | null {
  try {
    if (typeof globalThis !== 'undefined' && 'localStorage' in globalThis && globalThis.localStorage) {
      return globalThis.localStorage;
    }
  } catch {
    // Storage unavailable (private/sandboxed context).
  }
  return null;
}

const VALID_BOUNDARY_SET = new Set<string>(PANE_BOUNDARIES);

/** Loads persisted pane widths safely, discarding malformed or non-finite values. */
export function loadPaneWidths(storage: StorageLike | null = defaultStorage()): StoredPaneWidths {
  if (!storage) return {};
  try {
    const raw = storage.getItem(PANE_WIDTHS_STORAGE_KEY);
    if (!raw) return {};
    const parsed: unknown = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return {};
    const result: StoredPaneWidths = {};
    for (const [key, value] of Object.entries(parsed as Record<string, unknown>)) {
      if (VALID_BOUNDARY_SET.has(key) && typeof value === 'number' && Number.isFinite(value) && value > 0) {
        result[key as PaneBoundary] = value;
      }
    }
    return result;
  } catch {
    return {};
  }
}

/** Saves persisted pane widths cleanly under `pane.widths`. */
export function savePaneWidths(
  widths: StoredPaneWidths,
  storage: StorageLike | null = defaultStorage()
): void {
  if (!storage) return;
  try {
    const clean: Record<string, number> = {};
    for (const boundary of PANE_BOUNDARIES) {
      const value = widths[boundary];
      if (typeof value === 'number' && Number.isFinite(value) && value > 0) {
        clean[boundary] = Math.round(value * 100) / 100;
      }
    }
    storage.setItem(PANE_WIDTHS_STORAGE_KEY, JSON.stringify(clean));
  } catch {
    // Ignore quota / security errors.
  }
}
