// The one bar along the top of every place: Home when it is on, then Mail, Calendar and Projects as words, then which mail is on show, Find and the one thing made here, with the Windows window buttons at its end.
import React from 'react';
import { Dot, TextButton } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { useInk } from '../../theme/ThemeProvider';
import type { AppPlace } from '../../types/models';
import { sendCalendarCommand } from './calendarCommands';
import { CalendarsMenu } from './CalendarsMenu';
import { MailMenu } from './MailMenu';
import { BarWord, useColumns, useWindowWidth } from './UnfoldKit';
import { pageFill, UNFOLD } from './unfoldStyle';
import { useWindowControls, WindowControls, type DragCss } from './WindowControls';

export interface UnfoldTopBarProps {
  readonly updateVersion?: string | null;
  readonly onInstallUpdate?: () => void;
}

export function UnfoldTopBar({ updateVersion = null, onInstallUpdate }: UnfoldTopBarProps): React.ReactElement {
  const ink = useInk();
  const app = useApp();
  const columns = useColumns();
  const width = useWindowWidth();
  const controls = useWindowControls();
  const place = app.activePlace;
  // The same three fits as on the Mac: with the keys, without them, and short.
  const keys = width >= 900;
  const short = width < 760;
  // The window buttons and every word have to fit in the narrowest window.
  const tight = width < 640;
  const gap = tight ? 10 : short ? 14 : 22;
  const quiet: DragCss = { WebkitAppRegion: 'no-drag' };

  const failed = place !== 'calendar' && Boolean(app.status.calendar?.error);
  const kept = place !== 'calendar' && Boolean(app.eventForm?.open);
  const go = (to: AppPlace) => (): void => app.setActivePlace(to);

  const bar: DragCss = {
    WebkitAppRegion: 'drag',
    ...pageFill(ink),
    display: 'flex',
    alignItems: 'center',
    gap,
    height: UNFOLD.bar,
    // The window buttons take this end's room here, so a narrow bar starts at the edge.
    paddingLeft: width < 720 ? columns.leading : columns.middle,
    borderBottom: 'var(--unfold-rule)',
    userSelect: 'none',
    flexShrink: 0,
    position: 'relative',
    zIndex: 30,
  };

  return (
    <header
      aria-label="Woozy Mail"
      data-testid="unfold-top-bar"
      onDoubleClick={(event) => {
        if (!(event.target as HTMLElement).closest('button, [role="menu"]')) controls.toggleMaximize();
      }}
      style={bar}
    >
      <nav aria-label="Places" style={{ ...quiet, display: 'flex', gap }}>
        {app.uiSettings.homeShown && (
          <BarWord
            title="Home"
            on={place === 'home'}
            aria-current={place === 'home' ? 'page' : undefined}
            help="Home, Ctrl+0"
            data-testid="bar-place-home"
            onClick={go('home')}
          />
        )}
        <BarWord
          title="Mail"
          on={place === 'mail'}
          aria-current={place === 'mail' ? 'page' : undefined}
          help="Mail, Ctrl+1"
          data-testid="bar-place-mail"
          onClick={go('mail')}
        />
        {app.preferences.showsCalendar && (
          <span style={{ position: 'relative', display: 'inline-flex' }}>
            <BarWord
              title="Calendar"
              on={place === 'calendar'}
              aria-current={place === 'calendar' ? 'page' : undefined}
              aria-label={failed ? 'Calendar, event not saved' : kept ? 'Calendar, event in progress' : 'Calendar'}
              help={
                failed ? 'Event not saved, Ctrl+2' : kept ? 'Go back to the event you were writing, Ctrl+2' : 'Calendar, Ctrl+2'
              }
              data-testid="bar-place-calendar"
              onClick={go('calendar')}
            />
            {(failed || kept) && (
              <span aria-hidden="true" style={{ position: 'absolute', top: 9, right: -7, display: 'inline-flex' }}>
                <Dot color={failed ? ink.red : ink.accent} size={6} />
              </span>
            )}
          </span>
        )}
        {app.preferences.showsTasks && (
          <BarWord
            title="Projects"
            on={place === 'tasks'}
            aria-current={place === 'tasks' ? 'page' : undefined}
            help="Projects and tasks, Ctrl+3"
            data-testid="bar-place-tasks"
            onClick={go('tasks')}
          />
        )}
      </nav>

      <div style={{ flex: 1, alignSelf: 'stretch', minWidth: 0 }} />

      <div style={{ ...quiet, display: 'flex', alignItems: 'center', gap }}>
        {updateVersion && (
          <TextButton
            title={short ? 'Update' : `Update to ${updateVersion}`}
            tone="accent"
            help={`Get Woozy Mail ${updateVersion}`}
            onClick={onInstallUpdate}
          />
        )}
        {place === 'mail' && <MailMenu />}
        {place === 'calendar' && <CalendarsMenu />}
        {!(tight || (short && place === 'mail')) && (
          <BarWord
            title="Find"
            shortcut={keys ? 'Ctrl+K' : undefined}
            help="Search and commands, Ctrl+K"
            data-testid="bar-find"
            onClick={() => app.toggleCommandBar()}
          />
        )}
        {place === 'calendar' && (
          <BarWord
            title={short ? 'New' : 'New event'}
            aria-label="New event"
            shortcut={keys ? 'N' : undefined}
            help="New event, N"
            data-testid="bar-new"
            onClick={() => sendCalendarCommand({ kind: 'new' })}
          />
        )}
        {(place === 'mail' || place === 'home') && (
          <BarWord
            title={short ? 'New' : 'New email'}
            aria-label="New email"
            shortcut={keys ? 'Ctrl+N' : undefined}
            help="New email, Ctrl+N"
            data-testid="bar-new"
            onClick={() => app.openCompose()}
          />
        )}
      </div>
      <WindowControls controls={controls} />
    </header>
  );
}
