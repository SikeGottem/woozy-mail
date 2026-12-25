// The panel an event opens in: the same tint as an open email, over the week it belongs to, with each thing to do on a ruled line.
import React, { type CSSProperties, type ReactNode } from 'react';
import { FloatingCard } from '../../components/ui';
import { useInk } from '../../theme/ThemeProvider';
import { EVENT_CARD_WIDTH } from '../calendar/calendarHelpers';
import { useNoteStyle } from './UnfoldKit';
import { openBandFill, wordsStyle } from './unfoldStyle';

export function OpenCard({
  'aria-label': label,
  style,
  children,
}: {
  readonly 'aria-label': string;
  readonly style?: CSSProperties;
  readonly children: ReactNode;
}): React.ReactElement {
  const ink = useInk();
  return (
    <FloatingCard width={EVENT_CARD_WIDTH} role="dialog" aria-label={label} style={{ padding: 18, ...openBandFill(ink), ...style }}>
      {children}
    </FloatingCard>
  );
}

/** One thing to do with the event, on a line of its own. */
export function EventWay({
  title,
  shortcut,
  strong = false,
  help,
  onClick,
}: {
  readonly title: string;
  readonly shortcut?: string;
  readonly strong?: boolean;
  readonly help?: string;
  readonly onClick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const note = useNoteStyle();
  return (
    <button type="button" title={help} aria-label={title} onClick={onClick} className="unfold-way woozy-focusable">
      <span className="unfold-action-title" style={wordsStyle(ink, 15, strong ? 600 : 400)}>
        {title}
      </span>
      {shortcut && (
        <span aria-hidden="true" style={note}>
          {shortcut}
        </span>
      )}
    </button>
  );
}
