// React Testing Library integration tests for ThemeProvider and all shared UI primitive controls across style themes.
import React from 'react';
import { describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { FloodPane, STANDARD_LOOK, STORAGE_KEYS, ThemeProvider, useInk, useTheme } from '../../../theme';
import {
  AccentSwatchDot,
  ActionRow,
  BadgePill,
  Banner,
  BoxField,
  CardDivider,
  CardSection,
  Chip,
  ChoiceCardGrid,
  DisclosureCard,
  Dropdown,
  EmptyState,
  FilledField,
  FilledWord,
  FloatingCard,
  getToastTone,
  GlassIconButton,
  IconButton,
  IconChip,
  InfoCard,
  KeyCap,
  KeyCapBadge,
  LineField,
  MailButton,
  MailIcon,
  MenuWord,
  PaneMath,
  PaneResizeHandle,
  PillBar,
  ProgressDot,
  SectionHeader,
  Segmented,
  SwitchToggle,
  TabRow,
  TextButton,
  ThemeSwatchTile,
  Tick,
  ToastStack,
  ToggleRow,
  ToolButton,
  ToolGroup,
  Tooltip,
} from '../index';
import { getTheme } from '../../../theme';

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

  it('supports v0.14.3 Controls & VisualKit craft (SwitchToggle showsLabel, KeyCapBadge, Banner details/dismiss, Tooltip, VisualKit tiles/grids/cards, expanded MailIcon set)', () => {
    const onSwitch = vi.fn();
    const onSecondary = vi.fn();
    const onDismiss = vi.fn();
    const onPill = vi.fn();
    const onChoice = vi.fn();
    const onAction = vi.fn();
    const onAccent = vi.fn();
    const onTheme = vi.fn();

    render(
      <ThemeProvider initialThemeId="bento" persist={false}>
        <SwitchToggle title="Hidden label switch" showsLabel={false} checked={true} onChange={onSwitch} />
        <KeyCap text="Ctrl+K" variant="badge" />
        <KeyCapBadge text="Alt+Space" />
        <Banner
          tone="amber"
          icon="exclamationmark.triangle.fill"
          text="AI provider paused"
          detail="Switched to local rules until connection returns."
          actionTitle="Check AI"
          onAction={onAction}
          secondaryActionTitle="Retry"
          onSecondaryAction={onSecondary}
          onDismiss={onDismiss}
        />
        <Tooltip content="Open Command Bar" shortcut="Ctrl+K">
          <button type="button">Command Trigger</button>
        </Tooltip>
        <CardSection
          title="AI & Appearance"
          subtitle="Visual kit controls"
          trailing={<BadgePill text="3 active" tone="accent" />}
        >
          <IconChip icon="sparkles" active />
          <PillBar<'all' | 'mail'>
            label="Filter"
            value="all"
            options={[
              { value: 'all', title: 'All' },
              { value: 'mail', title: 'Mail', icon: 'tray' },
            ]}
            onChange={onPill}
          />
          <CardDivider />
          <ChoiceCardGrid<'warm' | 'crisp'>
            label="Tone"
            value="warm"
            columns={2}
            options={[
              { value: 'warm', title: 'Warm', subtitle: 'Friendly and clear' },
              { value: 'crisp', title: 'Crisp', subtitle: 'Direct and brief' },
            ]}
            renderGraphic={(v) => <MailIcon icon={v === 'warm' ? 'sun.max' : 'bolt'} />}
            onChange={onChoice}
          />
          <ToggleRow
            title="Auto-brief inbox"
            subtitle="Summarise new mail quietly"
            icon="wand.and.stars"
            checked={false}
            onChange={onSwitch}
          />
          <ActionRow
            title="Manage Connections"
            subtitle="OpenAI, Gemini, Ollama"
            icon="globe"
            control={<MailButton title="Manage" onClick={onAction} />}
          />
        </CardSection>
        <DisclosureCard title="Advanced rules" subtitle="Optional overrides" icon="sliders">
          <span data-testid="disclosure-body">Hidden details</span>
        </DisclosureCard>
        <AccentSwatchDot name="Royal" hex="#2570E6" active={false} onPick={onAccent} />
        <ThemeSwatchTile theme={getTheme('noir')} active={false} onPick={onTheme} />
        <MailIcon icon="gearshape" />
        <MailIcon icon="paintpalette" />
        <MailIcon icon="keyboard" />
        <MailIcon icon="cpu" />
        <MailIcon icon="at" />
      </ThemeProvider>
    );

    // ThemeProvider sets forced-colors attribute cleanly
    expect(document.documentElement.getAttribute('data-forced-colors')).toBe('false');

    // SwitchToggle showsLabel={false} keeps accessible role name without visible text
    const hiddenLabelSwitch = screen.getByRole('switch', { name: 'Hidden label switch' });
    expect(hiddenLabelSwitch.textContent).toBe('');
    fireEvent.click(hiddenLabelSwitch);
    expect(onSwitch).toHaveBeenCalledWith(false);

    // KeyCapBadge renders tactile keycap text
    expect(screen.getByText('Alt+Space')).toBeTruthy();

    // Banner detail, secondary action, and dismiss button work
    expect(screen.getByText('Switched to local rules until connection returns.')).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Retry' }));
    expect(onSecondary).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByRole('button', { name: 'Dismiss' }));
    expect(onDismiss).toHaveBeenCalledTimes(1);

    // Tooltip opens immediately on keyboard focus and closes on Escape
    const trigger = screen.getByRole('button', { name: 'Command Trigger' });
    fireEvent.focus(trigger);
    expect(screen.getByRole('tooltip').textContent).toContain('Open Command Bar');
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(screen.queryByRole('tooltip')).toBeNull();

    // VisualKit PillBar, ChoiceCardGrid, ActionRow, DisclosureCard, Swatches
    fireEvent.click(screen.getByRole('radio', { name: 'Mail' }));
    expect(onPill).toHaveBeenCalledWith('mail');
    fireEvent.click(screen.getByRole('radio', { name: /Crisp/ }));
    expect(onChoice).toHaveBeenCalledWith('crisp');
    fireEvent.click(screen.getByRole('button', { name: 'Manage' }));
    expect(onAction).toHaveBeenCalledTimes(1);

    expect(screen.queryByTestId('disclosure-body')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: /Advanced rules/ }));
    expect(screen.getByTestId('disclosure-body')).toBeTruthy();

    fireEvent.click(screen.getByRole('radio', { name: /Royal/ }));
    expect(onAccent).toHaveBeenCalledTimes(1);
    fireEvent.click(screen.getByRole('radio', { name: /Noir/ }));
    expect(onTheme).toHaveBeenCalledTimes(1);

    cleanup();
  });
});
