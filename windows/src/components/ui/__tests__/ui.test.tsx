// React Testing Library integration tests for ThemeProvider and all shared UI primitive controls across style themes.
import React from 'react';
import { describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { FloodPane, STANDARD_LOOK, STORAGE_KEYS, ThemeProvider, useInk, useTheme } from '../../../theme';
import {
  Banner,
  BoxField,
  Chip,
  Dropdown,
  EmptyState,
  FilledField,
  FilledWord,
  FloatingCard,
  getToastTone,
  GlassIconButton,
  IconButton,
  InfoCard,
  KeyCap,
  LineField,
  MailButton,
  MailIcon,
  MenuWord,
  PaneMath,
  PaneResizeHandle,
  ProgressDot,
  SectionHeader,
  Segmented,
  SwitchToggle,
  TabRow,
  TextButton,
  Tick,
  ToastStack,
  ToolButton,
  ToolGroup,
} from '../index';

describe('ThemeProvider & UI primitive controls', () => {
  it('injects CSS vars & data-theme onto documentElement and exercises all core UI primitives', () => {
    const onPrimary = vi.fn();
    const onText = vi.fn();
    const onToggle = vi.fn();
    const onSeg = vi.fn();
    const onTab = vi.fn();
    const onResize = vi.fn();
    const onReset = vi.fn();
    const onUndo = vi.fn();
    const onChange = vi.fn();
    const onMenu = vi.fn();

    function InkProbe(): React.ReactElement {
      const ink = useInk();
      return <span data-testid="probe">{ink.themeID}</span>;
    }

    render(
      <ThemeProvider initialThemeId="neubrutal" persist={false}>
        <InkProbe />
        <MailButton title="Reply" icon="arrowshape.turn.up.left" onClick={onPrimary} />
        <MailButton title="Sending…" busy onClick={onPrimary} />
        <TextButton title="Open in Gmail" tone="accent" leaves onClick={onText} />
        <IconButton icon="archivebox" label="Archive" help="Archive, E" onClick={onText} />
        <ToolGroup>
          <ToolButton title="Archive" icon="archivebox" shortcutKey="E" onClick={onText} />
          <ToolButton title="Snooze" icon="clock" shortcutKey="B" onClick={onText} />
        </ToolGroup>
        <GlassIconButton icon="xmark" label="Close" help="Close, Esc" onClick={onText} />
        <Segmented
          label="Span"
          value="week"
          options={[
            { value: 'day', title: 'Day', help: 'Day, D' },
            { value: 'week', title: 'Week', help: 'Week, W' },
            { value: 'month', title: 'Month', help: 'Month, M' },
          ]}
          onChange={onSeg}
        />
        <TabRow
          items={[
            { id: 'all', title: 'All' },
            { id: 'unread', title: 'Unread' },
            { id: 'starred', title: 'Starred' },
          ]}
          value="all"
          onChange={onTab}
        />
        <Chip kind="choice" title="Approve" on onClick={onText} />
        <Chip kind="add" title="Step" onClick={onText} />
        <Chip kind="detail" title="Place" icon="mappin" onClick={onText} />
        <Chip kind="file" title="quarterly_report_2026_final.pdf" icon="doc" detail="2.4 MB" />
        <SwitchToggle title="Meet link" checked={false} onChange={onToggle} />
        <LineField label="Title" value="" onChange={() => {}} placeholder="New event" />
        <BoxField label="Notes" value="" onChange={() => {}} multiline placeholder="Write…" />
        <FilledField label="Start" value="2:00 pm" onChange={() => {}} />
        <FilledWord title="Thu 11 Dec" onClick={onText} />
        <MenuWord
          label="From"
          value="work"
          options={[
            { value: 'work', label: 'Work', tail: ', default' },
            { value: 'personal', label: 'Personal' },
          ]}
          onChange={onMenu}
        />
        <Dropdown
          label="Calendar"
          value="personal"
          options={[
            { value: 'personal', label: 'Personal', tail: ', just you' },
            { value: 'studio', label: 'Studio' },
          ]}
          onChange={onMenu}
        />
        <InfoCard tone="amber">Brief card</InfoCard>
        <Banner tone="red" text="Offline." actionTitle="Try again" onAction={onText} />
        <FloatingCard width={344}>Event details</FloatingCard>
        <SectionHeader title="Needs you" count={3} />
        <EmptyState title="Inbox zero." actionTitle="Next: Nadia" onAction={onText} />
        <ProgressDot />
        <KeyCap text="Ctrl+K" />
        <ToastStack
          toasts={[
            { id: '1', text: 'Oldest toast dropped' },
            { id: '2', text: 'Added to Personal', action: 'Undo', extra: 'Change', onAction: onUndo, onExtra: onChange },
            { id: '3', text: 'Sending to Nadia', action: 'Undo', countdownMs: 8000, onAction: onUndo },
          ]}
        />
        <PaneResizeHandle
          boundary="mailList"
          current={380}
          min={340}
          max={540}
          onResize={onResize}
          onReset={onReset}
        />
      </ThemeProvider>
    );

    expect(screen.getByTestId('probe').textContent).toBe('neubrutal');
    expect(document.documentElement.getAttribute('data-theme')).toBe('neubrutal');
    expect(document.documentElement.style.getPropertyValue('--ink-accent')).toBe('#A685FF');

    fireEvent.click(screen.getByRole('button', { name: 'Reply' }));
    expect(onPrimary).toHaveBeenCalledTimes(1);

    // Busy button ignores clicks
    fireEvent.click(screen.getByRole('button', { name: 'Sending…' }));
    expect(onPrimary).toHaveBeenCalledTimes(1);

    // Switch toggle fires next boolean
    fireEvent.click(screen.getByRole('switch', { name: 'Meet link' }));
    expect(onToggle).toHaveBeenCalledWith(true);

    // Segmented fires new option
    fireEvent.click(screen.getByRole('radio', { name: 'Month' }));
    expect(onSeg).toHaveBeenCalledWith('month');

    // TabRow fires new tab
    fireEvent.click(screen.getByRole('tab', { name: 'Unread' }));
    expect(onTab).toHaveBeenCalledWith('unread');

    // MenuWord opens popover and selects an option
    fireEvent.click(screen.getByRole('button', { name: 'From' }));
    fireEvent.click(screen.getByRole('option', { name: 'Personal' }));
    expect(onMenu).toHaveBeenCalledWith('personal');

    // ToastStack shows newest 2 only
    expect(screen.queryByText('Oldest toast dropped')).toBeNull();
    expect(screen.getByText('Added to Personal')).toBeTruthy();
    expect(screen.getByText('Sending to Nadia')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Change' }));
    expect(onChange).toHaveBeenCalledTimes(1);

    // PaneResizeHandle keyboard step (24px) & double-click reset
    const handle = screen.getByRole('separator', { name: 'Resize mail list' });
    fireEvent.keyDown(handle, { key: 'ArrowRight' });
    expect(onResize).toHaveBeenCalledWith(404);
    fireEvent.doubleClick(handle);
    expect(onReset).toHaveBeenCalledTimes(1);

    // PaneMath sanity check
    expect(PaneMath.defaultWidth('todayStrip', 1400)).toBe(212);
    expect(PaneMath.defaultWidth('todayStrip', 1400, { eventStrip: true })).toBe(252);

    cleanup();
  });

  it('switches themes live (Noir dot-primary, Riso FloodPane & SVG duotone filter)', () => {
    function Switcher(): React.ReactElement {
      const { themeId, setThemeId } = useTheme();
      const ink = useInk();
      return (
        <div>
          <span data-testid="active-theme">{themeId}</span>
          <span data-testid="primary-style">{ink.style.primary}</span>
          <button type="button" onClick={() => setThemeId('noir')}>
            Use Noir
          </button>
          <button type="button" onClick={() => setThemeId('riso')}>
            Use Riso
          </button>
          <FloodPane>
            <MailButton title="Compose" onClick={() => {}} />
          </FloodPane>
        </div>
      );
    }

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <Switcher />
      </ThemeProvider>
    );

    expect(screen.getByTestId('active-theme').textContent).toBe('classic');
    expect(screen.getByTestId('primary-style').textContent).toBe('filled');

    fireEvent.click(screen.getByRole('button', { name: 'Use Noir' }));
    expect(screen.getByTestId('active-theme').textContent).toBe('noir');
    expect(screen.getByTestId('primary-style').textContent).toBe('dot');
    expect(document.documentElement.getAttribute('data-style-primary')).toBe('dot');

    fireEvent.click(screen.getByRole('button', { name: 'Use Riso' }));
    expect(screen.getByTestId('active-theme').textContent).toBe('riso');
    expect(document.getElementById('woozy-duotone-filter')).not.toBeNull();

    cleanup();
  });

  it('syncs theme, accent, themeColours, and look resets across windows via storage events (UX-017, UX-020)', () => {
    window.localStorage.clear();
    function Observer(): React.ReactElement {
      const { themeId, customAccent, look, themeColours } = useTheme();
      return (
        <div>
          <span data-testid="sync-theme">{themeId}</span>
          <span data-testid="sync-accent">{customAccent ?? 'none'}</span>
          <span data-testid="sync-corners">{look.corners}</span>
          <span data-testid="sync-bg">{themeColours.noir?.background ?? 'none'}</span>
        </div>
      );
    }

    render(
      <ThemeProvider initialThemeId="classic" persist>
        <Observer />
      </ThemeProvider>
    );

    expect(screen.getByTestId('sync-theme').textContent).toBe('classic');

    fireEvent(
      window,
      new StorageEvent('storage', { key: STORAGE_KEYS.theme, newValue: 'noir' })
    );
    expect(screen.getByTestId('sync-theme').textContent).toBe('noir');

    fireEvent(
      window,
      new StorageEvent('storage', { key: STORAGE_KEYS.accent, newValue: '#ff2d95' })
    );
    expect(screen.getByTestId('sync-accent').textContent).toBe('#FF2D95');

    fireEvent(
      window,
      new StorageEvent('storage', {
        key: STORAGE_KEYS.look,
        newValue: JSON.stringify({ ...STANDARD_LOOK, corners: 'round' }),
      })
    );
    expect(screen.getByTestId('sync-corners').textContent).toBe('round');

    // Resetting look removes the localStorage key (newValue: null) and must restore STANDARD_LOOK
    fireEvent(
      window,
      new StorageEvent('storage', { key: STORAGE_KEYS.look, newValue: null })
    );
    expect(screen.getByTestId('sync-corners').textContent).toBe(STANDARD_LOOK.corners);

    fireEvent(
      window,
      new StorageEvent('storage', {
        key: STORAGE_KEYS.themeColours,
        newValue: JSON.stringify({ noir: { background: '#121212' } }),
      })
    );
    expect(screen.getByTestId('sync-bg').textContent).toBe('#121212');

    window.localStorage.clear();
    cleanup();
  });

  it('applies uppercase tracking to TabRow measurement probes in Noir (HIGH-04) and isolates Escape in popovers (UX-022)', () => {
    const parentWindowEsc = vi.fn();
    const onWindowKeyDown = (e: KeyboardEvent): void => {
      if (e.key === 'Escape' && !e.defaultPrevented) {
        parentWindowEsc();
      }
    };
    window.addEventListener('keydown', onWindowKeyDown);

    try {
      const { container } = render(
        <ThemeProvider initialThemeId="noir" persist={false}>
          <TabRow
            items={[
              { id: 'all', title: 'All' },
              { id: 'unread', title: 'Unread' },
            ]}
            value="all"
            onChange={() => {}}
          />
          <MenuWord
            label="From"
            value="work"
            options={[
              { value: 'work', label: 'Work' },
              { value: 'personal', label: 'Personal' },
            ]}
            onChange={() => {}}
          />
          <Dropdown
            label="Calendar"
            value="personal"
            options={[
              { value: 'personal', label: 'Personal' },
              { value: 'studio', label: 'Studio' },
            ]}
            onChange={() => {}}
          />
        </ThemeProvider>
      );

      // Hidden measurement probe must include Noir uppercase + positive letterSpacing to prevent overflow truncation (HIGH-04)
      const probeContainer = container.querySelector('[aria-hidden="true"]') as HTMLElement | null;
      expect(probeContainer).not.toBeNull();
      const firstProbe = probeContainer!.querySelector('span') as HTMLElement | null;
      expect(firstProbe?.style.textTransform).toBe('uppercase');
      expect(parseFloat(firstProbe?.style.letterSpacing ?? '0')).toBeGreaterThan(0);

      // Open MenuWord -> press Escape -> closes MenuWord WITHOUT triggering parent window Escape listener
      fireEvent.click(screen.getByRole('button', { name: 'From' }));
      expect(screen.getByRole('listbox')).toBeTruthy();
      fireEvent.keyDown(window, { key: 'Escape' });
      expect(screen.queryByRole('listbox')).toBeNull();
      expect(parentWindowEsc).not.toHaveBeenCalled();

      // Open Dropdown -> press Escape -> closes Dropdown WITHOUT triggering parent window Escape listener
      fireEvent.click(screen.getByRole('button', { name: 'Calendar' }));
      expect(screen.getByRole('listbox')).toBeTruthy();
      fireEvent.keyDown(window, { key: 'Escape' });
      expect(screen.queryByRole('listbox')).toBeNull();
      expect(parentWindowEsc).not.toHaveBeenCalled();
    } finally {
      window.removeEventListener('keydown', onWindowKeyDown);
      cleanup();
    }
  });

  it('draws contrasting checkmarks on Noir Dark Tick & MailIcon (UX-049) and classifies failed toasts cleanly', () => {
    const { container } = render(
      <ThemeProvider initialThemeId="noir" forceDark persist={false}>
        <Tick done />
        <MailIcon icon="checkmark.circle.fill" color="#FFFFFF" />
        <PaneResizeHandle
          boundary="mailList"
          current={380}
          min={340}
          max={540}
          onResize={() => {}}
          onReset={() => {}}
        />
      </ThemeProvider>
    );

    const svgs = Array.from(container.querySelectorAll('svg'));
    expect(svgs.length).toBeGreaterThanOrEqual(2);
    // Tick done renders checkmark inside <svg stroke="#000000">
    expect(svgs[0].getAttribute('stroke')).toBe('#000000');
    // MailIcon('checkmark.circle.fill') with white circle renders <polyline stroke="#000000">
    const filledPoly = svgs[1].querySelector('polyline');
    expect(filledPoly?.getAttribute('stroke')).toBe('#000000');

    expect(getToastTone('Could not archive thread.')).toBe('failed');
    expect(getToastTone('Failed to schedule send.')).toBe('failed');
    expect(getToastTone('Cannot edit guest event.')).toBe('failed');
    expect(getToastTone('Unable to connect.')).toBe('failed');
    expect(getToastTone('Sending to Nadia')).toBe('note');
    expect(getToastTone('Archived')).toBe('done');

    cleanup();
  });
});
