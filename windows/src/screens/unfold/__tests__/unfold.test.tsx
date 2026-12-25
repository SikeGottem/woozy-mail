// Tests for Unfold's own pieces: the columns, the open tint, the calendar's free headline and narrow header, the top bar's places, the settings that went, and the keys on the sheet.
import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { createBridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { resolveInk, ThemeProvider } from '../../../theme';
import { THEMES } from '../../../theme/themes';
import { STANDARD_LOOK } from '../../../theme/types';
import type { CalendarEvent, InboxRow } from '../../../types/models';
import { SHORTCUT_CATALOG } from '../../../utils/shortcuts';
import { FTUEWorkspaceStep } from '../../ftue/FTUESteps';
import { SETTINGS_SEARCH_CATALOG } from '../../settings/SettingsSearchCatalog';
import { GeneralTab, MailTab, TasksTab } from '../../settings/SettingsTabs';
import { CalendarHeader } from '../CalendarHeader';
import { UnfoldTopBar } from '../UnfoldTopBar';
import { columnsAt, openTint } from '../unfoldStyle';
import { freeTodayWords, holdOpenRow, type UnfoldGroups } from '../unfoldWords';

afterEach(cleanup);

function inApp(children: React.ReactNode): ReturnType<typeof render> {
  return render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={createBridgeClient({ preferredMode: 'demo' })}>{children}</AppProvider>
    </ThemeProvider>
  );
}

const day = (h: number, m = 0): Date => new Date(2026, 10, 26, h, m);
const busy = (from: Date, to: Date, isFree = false): CalendarEvent =>
  ({ id: `${from.getTime()}`, start: from.toISOString(), end: to.toISOString(), isAllDay: false, isFree, myResponse: null }) as CalendarEvent;

describe('the free headline', () => {
  it('says when the rest of the working day is free', () => {
    expect(freeTodayWords([], day(8))).toBe('Free all day');
    expect(freeTodayWords([], day(14))).toBe('Free from now on');
    expect(freeTodayWords([busy(day(16), day(18))], day(14))).toBe('Free until 4');
    expect(freeTodayWords([busy(day(14), day(15)), busy(day(16), day(17, 30))], day(14))).toBe('Free from 3 to 4, then after 5:30');
    expect(freeTodayWords([busy(day(14), day(18))], day(14))).toBe('Busy until 6');
    expect(freeTodayWords([], day(19))).toBe('The day is done');
  });

  it('leaves out events that show as free, and uses the 24-hour clock when that is on', () => {
    expect(freeTodayWords([busy(day(15), day(16), true)], day(14))).toBe('Free from now on');
    expect(freeTodayWords([busy(day(16), day(18))], day(14), true)).toBe('Free until 16:00');
  });
});

describe('measures and colour', () => {
  it('keeps three columns until the window is narrow, then stacks', () => {
    expect(columnsAt(1180)).toMatchObject({ left: 156, right: 118, gap: 32, open: 35, stacked: false });
    expect(columnsAt(760)).toMatchObject({ left: 104, right: 100, open: 26, stacked: false });
    expect(columnsAt(620)).toMatchObject({ open: 24, stacked: true });
  });

  it("takes the open tint from the theme's accent, or its wash where a theme keeps colour out", () => {
    const light = resolveInk('classic', STANDARD_LOOK, { osDark: false });
    expect(openTint(light)).toEqual({ ...light.accent, a: 0.11 });
    const dark = resolveInk('classic', { ...STANDARD_LOOK, appearance: 'dark' });
    expect(openTint(dark)).toEqual({ ...dark.accent, a: 0.17 });
    const plain = THEMES.map((t) => resolveInk(t.id, STANDARD_LOOK)).filter((ink) => ink.style.links === 'underlinedInk');
    expect(plain.length).toBeGreaterThan(0);
    for (const ink of plain) expect(openTint(ink)).toEqual(ink.wash);
  });
});

describe('the calendar header', () => {
  it('offers three days in place of a week in a narrow window', () => {
    const onSpan = vi.fn();
    const props = { now: day(14), headline: 'Free until 4', atToday: true, fetching: false, onStep: () => {}, onToday: () => {}, onSpan, onEmpty: () => {} };
    const { rerender } = render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <CalendarHeader {...props} span="week" narrow={false} />
      </ThemeProvider>
    );
    expect(screen.getByRole('heading', { level: 1, name: 'Free until 4' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Week' })).toBeTruthy();
    rerender(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <CalendarHeader {...props} span="threeDay" narrow />
      </ThemeProvider>
    );
    expect(screen.getByRole('button', { name: '3 days' }).getAttribute('aria-pressed')).toBe('true');
    fireEvent.click(screen.getByRole('button', { name: 'Month' }));
    expect(onSpan).toHaveBeenCalledWith('month');
  });
});

describe('the top bar', () => {
  function HomeSwitch(): React.ReactElement {
    const { updateUiSettings, uiSettings } = useApp();
    return (
      <button type="button" onClick={() => void updateUiSettings({ homeShown: !uiSettings.homeShown })}>
        Switch Home
      </button>
    );
  }

  it('lists the places as words, with Home first only while Home is on', async () => {
    inApp(
      <>
        <UnfoldTopBar />
        <HomeSwitch />
      </>
    );
    const places = await screen.findByRole('navigation');
    await waitFor(() => expect(within(places).getByText('Home', { selector: 'span:not([aria-hidden])' })).toBeTruthy());
    const words = (): string[] => within(places).getAllByRole('button').map((b) => b.getAttribute('aria-label') ?? '');
    expect(words()).toEqual(['Home', 'Mail', 'Calendar', 'Projects']);
    fireEvent.click(screen.getByRole('button', { name: 'Switch Home' }));
    await waitFor(() => expect(words()).toEqual(['Mail', 'Calendar', 'Projects']));
    fireEvent.click(within(places).getByRole('button', { name: 'Calendar' }));
    expect(within(places).getByRole('button', { name: 'Calendar' }).getAttribute('aria-current')).toBe('page');
    expect(screen.getByRole('button', { name: 'New event' })).toBeTruthy();
  });
});

describe('settings that went with the old layout', () => {
  const GONE = /second line|today (strip|beside)|projects in (sidebar )?rail|\brail\b/i;

  it('are in no tab, not in first-run setup and not in the search', async () => {
    for (const tab of [<GeneralTab key="g" />, <MailTab key="m" />, <TasksTab key="t" />, <FTUEWorkspaceStep key="f" />]) {
      const { container, unmount } = inApp(tab);
      await waitFor(() => expect(container.textContent?.length).toBeGreaterThan(50));
      expect(container.textContent).not.toMatch(GONE);
      expect(screen.queryAllByRole('switch', { name: GONE })).toHaveLength(0);
      unmount();
    }
    for (const entry of SETTINGS_SEARCH_CATALOG) {
      expect([entry.title, entry.subtitle, ...entry.keywords].join(' ')).not.toMatch(GONE);
    }
  });
});

describe('the open email keeps its place', () => {
  const row = (id: string): InboxRow => ({ id }) as InboxRow;
  const groups = (some: Partial<Record<keyof UnfoldGroups, string>>): UnfoldGroups => {
    const of = (ids = ''): InboxRow[] => ids.split('').map(row);
    return { owed: [], silent: [], noReply: [], need: of(some.need), unread: [], fyi: of(some.fyi), bulk: of(some.bulk) };
  };
  const before = groups({ need: 'abc' });

  it('after the line it followed, whatever group it is in now', () => {
    expect(holdOpenRow(groups({ need: 'dac', fyi: 'b' }), 'b', before)).toEqual(groups({ need: 'dabc' }));
    expect(holdOpenRow(groups({ need: 'bac' }), 'b', before)).toEqual(before);
    expect(holdOpenRow(groups({ need: 'bc' }), 'b', before)).toEqual(groups({ need: 'bc' }));
  });

  it('but not once it has left the list, and never among the folded ones it left', () => {
    expect(holdOpenRow(groups({ need: 'dbc' }), 'a', before)).toEqual(groups({ need: 'dbc' }));
    const now = groups({ need: 'ba', bulk: 'c' });
    expect(holdOpenRow(now, 'b', groups({ need: 'a', bulk: 'bc' }))).toEqual(now);
  });
});

describe('the keys', () => {
  it('say what 1 to 4 and R do in an open email', () => {
    const email = SHORTCUT_CATALOG.filter((s) => s.group === 'openEmail');
    expect(email.find((s) => s.chord.startsWith('1'))?.description).toBe('Start that answer as a draft');
    expect(email.find((s) => s.chord === 'R')?.description).toBe('Write your own reply');
  });
});
