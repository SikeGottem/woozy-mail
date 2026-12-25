// Asks the calendar page to do something from the top bar: a new event, the free times sheet, or adding a date found in an email.
import { useEffect, useRef } from 'react';
import type { InboxRow } from '../../types/models';

export type CalendarCommand =
  | { readonly kind: 'new' }
  | { readonly kind: 'freeTimes' }
  | { readonly kind: 'suggestion'; readonly row: InboxRow };

const EVENT = 'woozy:calendar-command';

export function sendCalendarCommand(command: CalendarCommand): void {
  window.dispatchEvent(new CustomEvent<CalendarCommand>(EVENT, { detail: command }));
}

/** The calendar page listens with this. */
export function useCalendarCommands(onCommand: (command: CalendarCommand) => void): void {
  const latest = useRef(onCommand);
  latest.current = onCommand;
  useEffect(() => {
    const listen = (event: Event): void => latest.current((event as CustomEvent<CalendarCommand>).detail);
    window.addEventListener(EVENT, listen);
    return () => window.removeEventListener(EVENT, listen);
  }, []);
}
