// The calendar's header: today at the left, when you are free as the headline, then Back, Today, Next and how much to show.
import React from 'react';
import { ProgressDot } from '../../components/ui';
import { rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import type { CalendarSpan } from '../../types/models';
import { LONG_MONTHS, LONG_WEEKDAYS, spanNoun } from '../calendar/calendarHelpers';
import { BarWord, useColumns } from './UnfoldKit';
import { headlineStyle, wordsStyle } from './unfoldStyle';

export interface CalendarHeaderProps {
  readonly now: Date;
  readonly headline: string;
  readonly atToday: boolean;
  readonly fetching: boolean;
  readonly span: CalendarSpan;
  /** Week shows as three days in a narrow window. */
  readonly narrow: boolean;
  readonly onStep: (direction: -1 | 1) => void;
  readonly onToday: () => void;
  readonly onSpan: (span: CalendarSpan) => void;
  /** A click on the header's empty space. */
  readonly onEmpty: () => void;
}

export function CalendarHeader({
  now,
  headline,
  atToday,
  fetching,
  span,
  narrow,
  onStep,
  onToday,
  onSpan,
  onEmpty,
}: CalendarHeaderProps): React.ReactElement {
  const ink = useInk();
  const { stacked: small } = useColumns();
  // The headline and the words need the wide layout's room to share a line.
  const stacked = small || narrow;
  const noun = spanNoun(span);
  const shown = narrow && span === 'threeDay' ? 'week' : span;
  const spans: readonly (readonly [CalendarSpan, string, string])[] = [
    ['day', 'Day', 'D'],
    ['week', narrow ? '3 days' : 'Week', 'W'],
    ['month', 'Month', 'M'],
  ];

  return (
    <header
      aria-label="Calendar header"
      data-stacked={stacked}
      className="unfold-calendar-header"
      onClick={(event) => {
        if (!(event.target as HTMLElement).closest('button')) onEmpty();
      }}
    >
      <div className="unfold-calendar-today">
        <span style={{ ...wordsStyle(ink, 15, 600), color: rgbaToCss(ink.primary) }}>{LONG_WEEKDAYS[now.getDay()]}</span>
        <span style={{ ...wordsStyle(ink, 15), color: rgbaToCss(ink.secondary) }}>
          {now.getDate()} {LONG_MONTHS[now.getMonth()]}
        </span>
      </div>
      <div className="unfold-calendar-title">
        <h1
          data-testid="calendar-period-title"
          className="woozy-role-display"
          title={atToday && span !== 'month' ? 'Between 8 am and 6 pm today, from the calendars on show' : headline}
          style={{ ...headlineStyle(ink, stacked ? 22 : 26, 600), margin: 0, color: rgbaToCss(ink.primary) }}
        >
          {headline}
        </h1>
        {fetching && <ProgressDot label="Fetching your calendar" />}
      </div>
      <div className="unfold-calendar-words">
        <div className="unfold-calendar-steps">
          <BarWord title="Back" aria-label={`Previous ${noun}`} help={`Previous ${noun}, K`} onClick={() => onStep(-1)} />
          <BarWord
            title="Today"
            on={atToday}
            aria-current={atToday ? 'date' : undefined}
            help={span === 'day' ? 'Today, T' : `This ${noun}, T`}
            data-testid="calendar-today"
            onClick={onToday}
          />
          <BarWord title="Next" aria-label={`Next ${noun}`} help={`Next ${noun}, J`} onClick={() => onStep(1)} />
        </div>
        <div role="group" aria-label="How much to show" className="unfold-calendar-steps">
          {spans.map(([value, word, key]) => (
            <BarWord
              key={value}
              title={word}
              on={shown === value}
              aria-pressed={shown === value}
              help={`${word}, ${key}`}
              onClick={() => onSpan(value)}
            />
          ))}
        </div>
      </div>
    </header>
  );
}
