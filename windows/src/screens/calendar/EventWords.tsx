// The words in a timed event's block: its name and when, and what gives way first when the block is short of room.
import React, { useLayoutEffect, useRef } from 'react';
import { useInk } from '../../theme/ThemeProvider';
import { wordsStyle } from '../unfold/unfoldStyle';
import { HOUR_HEIGHT } from './calendarHelpers';

export interface EventWordsProps {
  readonly title: string;
  /** "4 to 5:30 pm", with the place after it in the day view. */
  readonly when: string;
  /** The start alone, for a short event's one line. */
  readonly starts: string;
  readonly height: number;
  readonly width: number;
  readonly color: string;
  readonly struck: boolean;
  readonly ground?: React.CSSProperties['background'];
}

/** The name in up to three lines with the time under it; then both on one line; then the name alone. The first that fits. */
export function EventWords({ title, when, starts, height, width, color, struck, ground }: EventWordsProps): React.ReactElement {
  const ink = useInk();
  const ref = useRef<HTMLDivElement>(null);
  const short = height < 2 * HOUR_HEIGHT - 10;

  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const room = height - (height > 26 ? 10 : 2);
    const fits = (): boolean => el.offsetHeight <= room + 0.5 && el.scrollWidth <= el.clientWidth;
    for (const fit of short ? ['full', 'line', 'two', 'one'] : ['full', 'three', 'one']) {
      el.dataset.fit = fit;
      if (fit === 'one' || fits()) break;
    }
  }, [title, when, starts, height, width, short, ink]);

  return (
    <div ref={ref} data-fit="full" className="unfold-event-words" style={{ color, background: ground }}>
      <span className="unfold-event-title" style={{ ...wordsStyle(ink, 13, 600), lineHeight: '16px', textDecoration: struck ? 'line-through' : undefined }}>
        {title}
      </span>
      <span className="unfold-event-when woozy-tabular-nums" style={{ ...wordsStyle(ink, 13), lineHeight: '16px' }}>
        {when}
      </span>
      <span className="unfold-event-starts woozy-tabular-nums" aria-hidden="true" style={{ ...wordsStyle(ink, 13), lineHeight: '16px' }}>
        {starts}
      </span>
    </div>
  );
}
