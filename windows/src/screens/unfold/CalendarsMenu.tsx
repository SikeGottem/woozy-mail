// "Calendars" in the top bar: opens the small month, the calendars to switch on and off, their sets, today's tasks and the dates found in mail.
import React, { useMemo, useRef, useState } from 'react';
import { useApp } from '../../state/AppContext';
import { CalendarSidebar } from '../calendar/CalendarSidebar';
import { sendCalendarCommand } from './calendarCommands';
import { BarWord } from './UnfoldKit';
import { anchorOf, type MenuAnchor } from './UnfoldMenu';
import { UnfoldPopover } from './UnfoldPopover';

const WIDTH = 290;

export function CalendarsMenu(): React.ReactElement {
  const { hiddenCalendarIds, calendarEvents } = useApp();
  const word = useRef<HTMLButtonElement>(null);
  const [anchor, setAnchor] = useState<MenuAnchor | null>(null);
  const hidden = hiddenCalendarIds.length > 0;
  const visible = useMemo(() => {
    const off = new Set(hiddenCalendarIds);
    return calendarEvents.filter((event) => !off.has(event.calendarId));
  }, [calendarEvents, hiddenCalendarIds]);
  const now = useMemo(() => new Date(), [anchor]);
  const close = (): void => setAnchor(null);

  return (
    <>
      <BarWord
        ref={word}
        title="Calendars"
        chevron
        on={hidden || anchor !== null}
        aria-label={hidden ? 'Calendars, some are hidden' : 'Calendars'}
        aria-haspopup="dialog"
        aria-expanded={anchor !== null}
        help="Jump to a day, show or hide a calendar, and see dates from your mail"
        data-testid="calendars-menu"
        onClick={() => setAnchor((open) => (open ? null : anchorOf(word.current)))}
      />
      {anchor && (
        <UnfoldPopover label="Calendars" anchor={anchor} width={WIDTH} height={640} onClose={close} data-testid="calendars-popover">
          <CalendarSidebar
            width={WIDTH}
            now={now}
            visibleEvents={visible}
            onOpenFreeTimes={() => {
              close();
              sendCalendarCommand({ kind: 'freeTimes' });
            }}
            onAddMailEventSuggestion={(row) => {
              close();
              sendCalendarCommand({ kind: 'suggestion', row });
            }}
          />
        </UnfoldPopover>
      )}
    </>
  );
}
