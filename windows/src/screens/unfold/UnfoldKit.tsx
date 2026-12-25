// The small pieces every Unfold screen is made of: the columns for the window's width, full-width lines, rules, bar words, and action words with the key that does the same.
import React, {
  createContext,
  useContext,
  useEffect,
  useMemo,
  useState,
  type CSSProperties,
  type ReactNode,
} from 'react';
import { ProgressDot } from '../../components/ui';
import { rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { columnsAt, UNFOLD, unfoldVars, wordsStyle, type UnfoldColumns } from './unfoldStyle';
import './unfold.css';

const ColumnsContext = createContext<UnfoldColumns | null>(null);

function windowWidth(): number {
  return typeof window !== 'undefined' && window.innerWidth > 0 ? window.innerWidth : 1180;
}

/** Follows the window's width. */
export function useWindowWidth(watch = true): number {
  const [width, setWidth] = useState(windowWidth);
  useEffect(() => {
    if (!watch) return undefined;
    const onResize = (): void => setWidth(windowWidth());
    window.addEventListener('resize', onResize);
    return () => window.removeEventListener('resize', onResize);
  }, [watch]);
  return width;
}

/** The columns in use. Works outside a frame too, from the window's own width. */
export function useColumns(): UnfoldColumns {
  const given = useContext(ColumnsContext);
  // Every line asks: inside a frame, none of them watches the window itself.
  const width = useWindowWidth(given === null);
  return given ?? columnsAt(width);
}

/** Sets the columns and Unfold's CSS variables for everything inside it. */
export function UnfoldFrame({
  children,
  width,
  className,
  style,
  ...rest
}: {
  readonly children: ReactNode;
  readonly width?: number;
  readonly className?: string;
  readonly style?: CSSProperties;
} & Omit<React.HTMLAttributes<HTMLDivElement>, 'style' | 'className'>): React.ReactElement {
  const ink = useInk();
  const measured = useWindowWidth();
  const at = columnsAt(width ?? measured);
  const vars = useMemo(() => unfoldVars(ink, at), [ink, at]);
  return (
    <ColumnsContext.Provider value={at}>
      <div {...rest} className={className} style={{ ...vars, ...style }}>
        {children}
      </div>
    </ColumnsContext.Provider>
  );
}

/** Quiet small text: a key, or a note beside a word. */
export function useNoteStyle(size: 'note' | 'small' = 'note'): CSSProperties {
  const ink = useInk();
  const typo = resolveRoleTypography(ink, size, 400, 'body');
  return {
    fontFamily: typo.fontFamily,
    fontSize: typo.fontSizePx,
    lineHeight: typo.lineHeightCss,
    color: rgbaToCss(ink.secondary),
  };
}

/** The three columns of a line, or one column when stacked. */
export function UnfoldLine({
  height,
  who,
  children,
  end,
  className,
  style,
}: {
  readonly height: number;
  readonly who: ReactNode;
  readonly children: ReactNode;
  readonly end?: ReactNode;
  readonly className?: string;
  readonly style?: CSSProperties;
}): React.ReactElement {
  const { stacked } = useColumns();
  return (
    <span
      data-stacked={stacked}
      className={className ? `unfold-line ${className}` : 'unfold-line'}
      style={{ minHeight: stacked ? undefined : height, ...style }}
    >
      <span className="unfold-who">{who}</span>
      <span className="unfold-middle">{children}</span>
      <span className="unfold-end">{end}</span>
    </span>
  );
}

/** A line that only says something, in the middle column. */
export function PlainLine({
  children,
  tall = false,
  ruled = false,
  style,
  'data-testid': testId,
}: {
  readonly children: ReactNode;
  readonly tall?: boolean;
  readonly ruled?: boolean;
  readonly style?: CSSProperties;
  readonly 'data-testid'?: string;
}): React.ReactElement {
  return (
    <div
      data-testid={testId}
      className={ruled ? 'unfold-plain unfold-ruled' : 'unfold-plain'}
      style={{ minHeight: tall ? UNFOLD.need : UNFOLD.read, ...style }}
    >
      {children}
    </div>
  );
}

export function Chevron({ up = false, right = false }: { readonly up?: boolean; readonly right?: boolean }): React.ReactElement {
  return (
    <svg
      aria-hidden="true"
      width="10"
      height="10"
      viewBox="0 0 10 10"
      fill="none"
      stroke="var(--ink-secondary)"
      strokeWidth="1.6"
      strokeLinecap="round"
      strokeLinejoin="round"
      style={{ flexShrink: 0, transform: up ? 'rotate(180deg)' : right ? 'rotate(-90deg)' : undefined }}
    >
      <path d="M1.5 3.2 5 6.8 8.5 3.2" />
    </svg>
  );
}

export interface BarWordProps extends Omit<React.ButtonHTMLAttributes<HTMLButtonElement>, 'title'> {
  readonly title: string;
  /** The shortcut that does the same, drawn quietly after the word. */
  readonly shortcut?: string;
  readonly on?: boolean;
  readonly chevron?: boolean;
  readonly help?: string;
  readonly size?: number;
}

/** A word in the top bar or a header: semibold ink for the one in use, quiet otherwise, ink under the pointer. */
export const BarWord = React.forwardRef<HTMLButtonElement, BarWordProps>(function BarWord(
  { title, shortcut, on = false, chevron = false, help, size = 15, className, style, children, ...rest },
  ref
) {
  const ink = useInk();
  const note = useNoteStyle('small');
  const heavy = wordsStyle(ink, size, 600);
  const face = on ? heavy : wordsStyle(ink, size, 400);
  return (
    <button
      type="button"
      // A click leaves the focus where it was, so the next key pressed does not ring the word. A menu's word keeps it, to give it back.
      onMouseDown={rest['aria-haspopup'] ? undefined : (event) => event.preventDefault()}
      {...rest}
      ref={ref}
      title={help}
      aria-label={rest['aria-label'] ?? title}
      data-on={on}
      className={`unfold-word woozy-focusable${className ? ` ${className}` : ''}`}
      style={style}
    >
      <span className="unfold-word-face" style={face}>
        <span aria-hidden="true" style={heavy}>
          {title}
        </span>
        <span>{title}</span>
      </span>
      {chevron && <Chevron />}
      {shortcut && (
        <span aria-hidden="true" style={note}>
          {shortcut}
        </span>
      )}
      {children}
    </button>
  );
});

export interface ActionRowProps extends Omit<React.ButtonHTMLAttributes<HTMLButtonElement>, 'title'> {
  readonly title: string;
  readonly shortcut?: string;
  readonly busy?: boolean;
  readonly help?: string;
}

/** Words that do something, with the key that does the same. Fills its column, so a click anywhere on the row counts. */
export const ActionRow = React.forwardRef<HTMLButtonElement, ActionRowProps>(function ActionRow(
  { title, shortcut, busy = false, help, className, style, onClick, ...rest },
  ref
) {
  const ink = useInk();
  const note = useNoteStyle();
  return (
    <button
      type="button"
      {...rest}
      ref={ref}
      title={help}
      aria-label={rest['aria-label'] ?? title}
      aria-busy={busy || undefined}
      aria-keyshortcuts={shortcut && shortcut.length === 1 ? shortcut : undefined}
      onClick={busy ? undefined : onClick}
      className={`unfold-action woozy-focusable${className ? ` ${className}` : ''}`}
      style={{ height: UNFOLD.action, ...style }}
    >
      <span className="unfold-action-title" style={wordsStyle(ink, 15)}>
        {title}
      </span>
      {busy ? (
        <ProgressDot decorative />
      ) : shortcut ? (
        <span aria-hidden="true" style={note}>
          {shortcut}
        </span>
      ) : null}
    </button>
  );
});
