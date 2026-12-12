// Home dashboard with a top summary on smaller panels and three columns when there is room.
import React, {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
} from 'react';
import { ToastStack, type ToastItem as UiToastItem } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import {
  accountDot,
  BLACK,
  HOME_LOOK_CONSTANTS,
  isSquareMark,
  parseHex,
  projectDot,
  ratio,
  rgba,
  rgbaToCss,
  sampleImageExtremes,
  WHITE,
  withAlpha,
} from '../../theme/contrast';
import { resolveFontStack, resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useHomeLook, useInk, useTheme } from '../../theme/ThemeProvider';
import {
  HOME_SPACE,
  HOME_TYPE,
  ROOT_LAYOUT,
  SPACE,
  STROKE,
  type HomeLook,
  type HomePictureExtremes,
  type MailInk,
  type RGBA,
} from '../../theme/types';
import type {
  CalendarEvent,
  FollowUp,
  HomeSnapshot,
  InboxRow,
  Project,
  ProjectDetail,
  TodoTask,
} from '../../types/models';
import { diffCivilDays, formatClock24ToLabel, formatIsoDate, startOfLocalDay } from '../../utils/dateParser';
import {
  buildHomeSentence,
  computeHomeNextEvent,
  HOME_CAPS,
  shortEventClock,
  type HomePill,
} from '../../utils/homeContent';
import { isImeComposing, isTypingTarget } from '../../utils/shortcuts';
import { AIHealthAlertBanner } from '../compose/AIHealthAlertBanner';
import { getV14Prefs, type AIHealthAlert } from '../compose/v14WritingBridge';
import {
  formatSnoozeUntil,
  getFreshBrief,
  getRowImportance,
  getSmartLabelMeta,
  isPromoAutoFoldedRow,
} from '../mail/mailHelpers';

export interface HomeBackdropPicture {
  readonly dataUrl: string;
  readonly width?: number;
  readonly height?: number;
  readonly extremes?: HomePictureExtremes;
}

export interface HomeScreenProps {
  /** Overrides responsive compact detection (<760px stacks vertically). */
  readonly compact?: boolean;
  /** True when the 68px NavRail sits at the left edge (removes left outer gap). */
  readonly railed?: boolean;
  /** Optional custom user-picked Home picture (takes precedence over Windows desktop wallpaper). */
  readonly customPicture?: HomeBackdropPicture | null;
  /** Optional clock override for deterministic rendering & tests. */
  readonly now?: Date;
  /** Optional v0.14.3 AI health alert override (defaults to live bridge `ai.health.get`). */
  readonly aiHealthAlert?: AIHealthAlert | null;
  /** Optional callback when user dismisses the AI health alert. */
  readonly onDismissAiHealthAlert?: (id?: string) => void;
  /** Optional Smart Auto-Sort override (defaults to `preferences.smartAutoSort ?? true`). */
  readonly smartAutoSort?: boolean;
  /** Optional Promo Auto-Fold override (defaults to `preferences.promoAutoFold ?? true`). */
  readonly promoAutoFold?: boolean;
  readonly className?: string;
  readonly style?: CSSProperties;
}

const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
const WEEKDAY_LONG = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
] as const;
const MONTH_SHORT = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'] as const;
const MONTH_LONG = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
] as const;

export interface V14HomeSnapshot extends HomeSnapshot {
  readonly waitingReplies: InboxRow[];
}

/**
 * Computes the Home card deadline/draft pill matching macOS `HomeContent.swift` v0.14.3:
 * - Only trusts `getFreshBrief(row)` (never shows stale deadlines after newer messages arrive).
 * - Uses short weekday (`Due Mon`) strictly for 2..6 days ahead, and day+month (`Due 25 Dec`) beyond 6 days.
 */
export function computeV14HomeCardPill(
  row: InboxRow,
  hasDraft: boolean,
  now: Date = new Date()
): HomePill | null {
  const deadline = getFreshBrief(row)?.deadline;
  if (deadline) {
    const days = diffCivilDays(formatIsoDate(now), deadline.date);
    if (days !== null) {
      if (days < 0) return { words: 'Late', filled: true, tone: 'late' };
      if (days === 0) return { words: 'Due today', filled: true, tone: 'soon' };
      if (days === 1) return { words: 'Due tomorrow', filled: false, tone: 'normal' };
      const parsed = new Date(`${deadline.date}T12:00:00`);
      if (Number.isFinite(parsed.getTime())) {
        if (days <= 6) {
          return { words: `Due ${WEEKDAY_SHORT[parsed.getDay()]}`, filled: false, tone: 'normal' };
        }
        return {
          words: `Due ${parsed.getDate()} ${MONTH_SHORT[parsed.getMonth()]}`,
          filled: false,
          tone: 'normal',
        };
      }
      return { words: `Due ${deadline.date}`, filled: false, tone: 'normal' };
    }
  }
  if (hasDraft) {
    return { words: 'Reply drafted', filled: false, tone: 'draft' };
  }
  return null;
}

/**
 * Pure v0.14.3 Home snapshot derivation matching macOS `HomeContent.swift` + `AppModel+Home.swift`:
 * - Uses `getFreshBrief` so stale AI briefs never surface in Needs You.
 * - Preserves starred bulk mail (`!isBulk || isStarred`) and excludes `promoAutoFolded` rows.
 * - Floats `importance === 'high'` Needs You cards first when `smartAutoSort` is enabled.
 * - Includes loose Today tasks only (`t.projectId == null`, avoiding double-counting project steps).
 * - Collects active Waiting Reply follow-up threads (capped at 3).
 */
export function buildV14HomeSnapshot(args: {
  now?: Date;
  rows: InboxRow[];
  events: CalendarEvent[];
  hiddenCalendarIds: string[];
  projects: Project[];
  todayTasks: TodoTask[];
  followUps?: Record<string, FollowUp>;
  smartAutoSort?: boolean;
  promoAutoFold?: boolean;
}): V14HomeSnapshot {
  const now = args.now ?? new Date();
  const todayStart = startOfLocalDay(now).getTime();
  const tomorrowStart = todayStart + 86_400_000;
  const hiddenSet = new Set(args.hiddenCalendarIds);
  const followUps = args.followUps ?? {};
  const smartAutoSort = args.smartAutoSort ?? true;
  const promoAutoFold = args.promoAutoFold ?? true;

  // Starred mail is NEVER folded out of Home; promoAutoFolded non-starred promos stay out of Needs You.
  const activeRows = args.rows.filter(
    (r) => r.thread.isStarred || (!r.thread.isBulk && !isPromoAutoFoldedRow(r, promoAutoFold))
  );

  const rawNeedRows = activeRows.filter(
    (r) => !r.thread.isReplied && !r.isHandled && getFreshBrief(r)?.kind === 'needsYou'
  );
  const needRows = smartAutoSort
    ? [...rawNeedRows].sort((a, b) => {
        const aHigh = getRowImportance(a) === 'high' ? 1 : 0;
        const bHigh = getRowImportance(b) === 'high' ? 1 : 0;
        return bHigh - aHigh;
      })
    : rawNeedRows;

  const needSet = new Set(needRows.map((r) => r.id));

  const waitingReplies = args.rows
    .filter((r) => Boolean(followUps[r.id] || r.followUp) && !needSet.has(r.id))
    .sort((a, b) => {
      const dueA = Date.parse((followUps[a.id] ?? a.followUp)?.due ?? '') || Number.MAX_SAFE_INTEGER;
      const dueB = Date.parse((followUps[b.id] ?? b.followUp)?.due ?? '') || Number.MAX_SAFE_INTEGER;
      return dueA - dueB;
    });

  const waitingSet = new Set(waitingReplies.map((r) => r.id));
  const readingRows = activeRows.filter((r) => !needSet.has(r.id) && !waitingSet.has(r.id));

  const todayEvents = args.events
    .filter((e) => {
      if (hiddenSet.has(e.calendarId)) return false;
      const s = Date.parse(e.start);
      const end = Date.parse(e.end);
      return Number.isFinite(s) && Number.isFinite(end) && s < tomorrowStart && end > todayStart;
    })
    .sort((a, b) => {
      if (a.isAllDay !== b.isAllDay) return a.isAllDay ? -1 : 1;
      return Date.parse(a.start) - Date.parse(b.start);
    });

  const comingTimedCount = todayEvents.filter(
    (e) => !e.isAllDay && Date.parse(e.end) > now.getTime()
  ).length;

  const activeProjects = args.projects.filter((p) => p.status === 'active');
  const canStartTotal = activeProjects.reduce((sum, p) => sum + p.canStartCount, 0);

  // AppModel+Home.swift:25 — loose tasks only (`projectId == null`) so project steps aren't duplicated under To do today.
  const looseTodos = args.todayTasks
    .filter((t) => t.status !== 'done' && t.status !== 'skipped' && t.projectId == null)
    .slice(0, HOME_CAPS.todos);

  return {
    month: MONTH_LONG[now.getMonth()],
    day: String(now.getDate()),
    dateLine: `${WEEKDAY_LONG[now.getDay()]}, ${now.getFullYear()}`,
    sentence: buildHomeSentence(needRows.length, comingTimedCount, canStartTotal),
    needCount: needRows.length,
    cards: needRows.slice(0, HOME_CAPS.cards),
    more: Math.max(0, needRows.length - HOME_CAPS.cards),
    reading: needRows.length === 0 ? readingRows.slice(0, HOME_CAPS.reading) : [],
    waitingReplies: waitingReplies.slice(0, HOME_CAPS.reading),
    events: todayEvents.slice(0, HOME_CAPS.events),
    projects: activeProjects.slice(0, HOME_CAPS.projects),
    todos: looseTodos,
  };
}

function senderDisplayName(row: InboxRow): string {
  const msgs = row.thread.messages;
  for (let i = msgs.length - 1; i >= 0; i -= 1) {
    if (!msgs[i].isFromMe) {
      return msgs[i].from.displayName || msgs[i].from.name || msgs[i].from.email;
    }
  }
  const last = msgs[msgs.length - 1];
  return last?.from.displayName || last?.from.name || last?.from.email || row.account.label;
}

function formatRowTime(iso: string, now: Date, is24Hour: boolean): string {
  const date = new Date(iso);
  if (!Number.isFinite(date.getTime())) return '';
  const diff = diffCivilDays(formatIsoDate(now), formatIsoDate(date));
  if (diff === 0) return shortEventClock(date, is24Hour);
  if (diff === -1) return 'Yesterday';
  if (diff !== null && diff > -7 && diff < 0) return WEEKDAY_SHORT[date.getDay()];
  return `${date.getDate()} ${MONTH_SHORT[date.getMonth()]}`;
}

function resolveProjectLead(
  project: Project,
  detail: ProjectDetail | undefined
): { readonly title: string; readonly meta: string } | null {
  if (detail) {
    const activeSteps = detail.steps.filter((s) => !s.isIdea);
    const doneIds = new Set(activeSteps.filter((s) => s.status === 'done').map((s) => s.id));
    for (const ext of detail.external) {
      if (ext.status === 'done') doneIds.add(ext.id);
    }

    const doing = activeSteps.find((s) => s.status === 'in_progress');
    if (doing) {
      return {
        title: doing.title,
        meta: `${project.name} · Doing now`,
      };
    }

    const canStart = activeSteps.filter(
      (s) => s.status === 'todo' && s.after.every((dep) => doneIds.has(dep))
    );
    if (canStart.length > 0) {
      const label = canStart.length === 1 ? 'Can start' : `${canStart.length} can start`;
      return {
        title: canStart[0].title,
        meta: `${project.name} · ${label}`,
      };
    }
    return null;
  }

  if (project.nowTitle) {
    return {
      title: project.nowTitle,
      meta: `${project.name} · Doing now`,
    };
  }
  if (project.canStartCount > 0) {
    const label = project.canStartCount === 1 ? 'Can start' : `${project.canStartCount} can start`;
    return {
      title: project.name,
      meta: `${project.name} · ${label}`,
    };
  }
  return null;
}

function resolveProjectSquareColor(ink: MailInk, project: Project): RGBA {
  if (ink.style.dots === 'ink') {
    return projectDot(ink, project.name) ?? ink.secondary;
  }
  const custom = parseHex(project.color);
  if (custom) return custom;
  const hashed = projectDot(ink, project.name);
  if (hashed) return hashed;
  return ink.dots[project.id % ink.dots.length] ?? ink.accent;
}

/**
 * Samples 97th/3rd-percentile luminance extremes from a dataUrl image on a 24×24 canvas
 * matching HomePicture.extremes (`HomeLook.swift:301-323`). Falls back conservatively to
 * `{ bright: WHITE, dark: BLACK }` if canvas decoding is unavailable (e.g. headless jsdom).
 */
async function measureDataUrlExtremes(
  dataUrl: string
): Promise<{ readonly extremes: HomePictureExtremes; readonly width: number; readonly height: number }> {
  const fallback = { extremes: { bright: WHITE, dark: BLACK }, width: 1920, height: 1080 };
  if (typeof document === 'undefined' || typeof Image === 'undefined') return fallback;
  const isJsdom = typeof navigator !== 'undefined' && /jsdom/i.test(navigator.userAgent);
  if (isJsdom) return fallback;

  return new Promise((resolve) => {
    const img = new Image();
    img.onload = () => {
      try {
        const canvas = document.createElement('canvas');
        const side = 24;
        canvas.width = side;
        canvas.height = side;
        const ctx = canvas.getContext('2d');
        if (!ctx) {
          resolve({ extremes: fallback.extremes, width: img.naturalWidth || 1920, height: img.naturalHeight || 1080 });
          return;
        }
        ctx.drawImage(img, 0, 0, side, side);
        const bytes = ctx.getImageData(0, 0, side, side).data;
        resolve({
          extremes: sampleImageExtremes(bytes),
          width: img.naturalWidth || 1920,
          height: img.naturalHeight || 1080,
        });
      } catch {
        resolve(fallback);
      }
    };
    img.onerror = () => resolve(fallback);
    img.src = dataUrl;
  });
}

// MARK: - Subcomponents

function HomeLabel({
  text,
  quietCss,
  style,
}: {
  readonly text: string;
  readonly quietCss: string;
  readonly style?: CSSProperties;
}): React.ReactElement {
  const ink = useInk();
  const typo = resolveRoleTypography(ink, 'note', 600, 'label');
  return (
    <h2
      className="woozy-role-label"
      style={{
        margin: 0,
        fontFamily: typo.fontFamily,
        fontSize: typo.fontSizePx,
        fontWeight: typo.fontWeight,
        letterSpacing: typo.letterSpacingPx,
        lineHeight: typo.lineHeightCss,
        color: quietCss,
        whiteSpace: 'nowrap',
        overflow: 'hidden',
        textOverflow: 'ellipsis',
        flexShrink: 0,
        ...style,
      }}
    >
      {text}
    </h2>
  );
}

function HomeHairline({
  vertical,
  colorCss,
}: {
  readonly vertical: boolean;
  readonly colorCss: string;
}): React.ReactElement {
  return (
    <div
      aria-hidden="true"
      style={{
        flexShrink: 0,
        backgroundColor: colorCss,
        width: vertical ? 0.5 : '100%',
        height: vertical ? 'auto' : 0.5,
        alignSelf: 'stretch',
      }}
    />
  );
}

function HomeCardPillView({
  pill,
  look,
}: {
  readonly pill: HomePill;
  readonly look: HomeLook;
}): React.ReactElement {
  const ink = useInk();
  const ruled = ink.style.cards === 'ruled';

  if (ruled) {
    const typo = resolveRoleTypography(ink, 'small', 400, 'label');
    const ruledPillColor = pill.filled
      ? ratio(ink.accentText, look.ground) >= 4.5
        ? ink.accentText
        : look.words
      : look.words;
    return (
      <span
        className="woozy-role-label"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          height: HOME_SPACE.pillHeight,
          fontFamily: typo.fontFamily,
          fontSize: typo.fontSizePx,
          fontWeight: typo.fontWeight,
          lineHeight: 1,
          color: rgbaToCss(ruledPillColor),
          textDecoration: 'underline',
          textUnderlineOffset: 3,
          whiteSpace: 'nowrap',
          flexShrink: 0,
        }}
      >
        {pill.words}
      </span>
    );
  }

  const typo = resolveRoleTypography(ink, 'small', 600, 'body');
  return (
    <span
      data-testid="home-card-pill"
      data-filled={pill.filled ? 'true' : 'false'}
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        height: HOME_SPACE.pillHeight,
        paddingLeft: SPACE.s,
        paddingRight: SPACE.s,
        borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
        backgroundColor: rgbaToCss(pill.filled ? ink.accent : ink.selection),
        color: rgbaToCss(pill.filled ? ink.onAccent : ink.primary),
        fontFamily: typo.fontFamily,
        fontSize: typo.fontSizePx,
        fontWeight: typo.fontWeight,
        lineHeight: 1,
        whiteSpace: 'nowrap',
        flexShrink: 0,
      }}
    >
      {pill.words}
    </span>
  );
}

interface HomeCardViewProps {
  readonly row: InboxRow;
  readonly look: HomeLook;
  readonly now: Date;
  readonly is24Hour: boolean;
  readonly hasDraft: boolean;
  readonly smartAutoSort: boolean;
  readonly picked: boolean;
  readonly onOpen: () => void;
  readonly onMouseEnter?: () => void;
}

function HomeCardView({
  row,
  look,
  now,
  is24Hour,
  hasDraft,
  smartAutoSort,
  picked,
  onOpen,
}: HomeCardViewProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const freshBrief = getFreshBrief(row);
  const title = freshBrief?.ask?.trim() || row.thread.subject;
  const sender = senderDisplayName(row);
  const time = formatRowTime(row.thread.lastDate, now, is24Hour);
  const smartLabel = smartAutoSort ? getSmartLabelMeta(row) : null;
  const showLabelTag = smartLabel && smartLabel.id !== 'action' ? smartLabel.displayName : null;
  const isHighImportance = smartAutoSort && getRowImportance(row) === 'high';
  const metaParts = [sender, row.account.label, time, showLabelTag].filter(Boolean);
  const meta = metaParts.join(' · ');
  const pill = computeV14HomeCardPill(row, hasDraft, now);

  const titleTypo = resolveRoleTypography(ink, 'body', 500, 'body');
  const metaTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  const isRuled = ink.style.cards === 'ruled';
  const radius = ink.style.squareShapes ? 0 : ink.radius.card;
  const outline = ink.style.outline;
  const hard = ink.style.hardShadow;
  const ringColor = rgbaToCss(withAlpha(look.words, 0.9));

  const cardBg = isRuled
    ? hovering
      ? rgbaToCss(withAlpha(look.words, 0.06))
      : 'transparent'
    : rgbaToCss(withAlpha(look.card, Math.min(1, look.card.a + (hovering ? 0.06 : 0))));

  const borderStyle = isRuled
    ? undefined
    : outline
      ? `${outline.width}px solid ${rgbaToCss(outline.colour)}`
      : ink.increaseContrast
        ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
        : undefined;

  const cardShadow =
    !isRuled && hard
      ? `${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`
      : undefined;

  const ruledTitleColor = withAlpha(look.words, look.words.a * HOME_LOOK_CONSTANTS.loud);
  const ruledMetaColor = withAlpha(look.words, look.words.a * HOME_LOOK_CONSTANTS.quiet);
  const ruledRuleColor = withAlpha(look.words, look.words.a * HOME_LOOK_CONSTANTS.hairline);

  return (
    <button
      type="button"
      data-testid={`home-need-card-${row.id}`}
      data-picked={picked ? 'true' : 'false'}
      aria-label={[title, meta, pill?.words].filter(Boolean).join(', ')}
      aria-selected={picked}
      title="Open in Mail"
      onClick={onOpen}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={isRuled ? 'woozy-row-ruled home-focus-ring' : 'home-focus-ring'}
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.m,
        width: '100%',
        minHeight: HOME_SPACE.card,
        paddingLeft: SPACE.l,
        paddingRight: SPACE.l,
        paddingTop: SPACE.s,
        paddingBottom: SPACE.s,
        borderRadius: isRuled ? 0 : radius,
        backgroundColor: cardBg,
        border: borderStyle ?? 'none',
        borderBottom: isRuled ? `var(--ink-hairline) solid ${rgbaToCss(ruledRuleColor)}` : borderStyle,
        boxShadow: cardShadow,
        outline: picked ? `${STROKE.ring}px solid ${ringColor}` : undefined,
        outlineOffset: picked ? 2 : undefined,
        textAlign: 'left',
        cursor: 'pointer',
        transition: 'background-color 120ms ease-out, outline-color 120ms ease-out',
      }}
    >
      {/* 2×24 vertical bar in account color */}
      <span
        aria-hidden="true"
        style={{
          display: 'inline-block',
          width: HOME_SPACE.barWidth,
          height: HOME_SPACE.barHeight,
          borderRadius: ink.style.squareShapes ? 0 : 9999,
          backgroundColor: rgbaToCss(accountDot(ink, row.account.colorIndex)),
          flexShrink: 0,
        }}
      />

      <span
        style={{
          display: 'flex',
          flexDirection: 'column',
          flex: 1,
          minWidth: 0,
        }}
      >
        <span
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: 6,
            minWidth: 0,
          }}
        >
          {isHighImportance && (
            <span
              data-testid={`home-card-important-${row.id}`}
              title="High importance"
              aria-label="High importance"
              style={{
                display: 'inline-block',
                width: 6,
                height: 6,
                borderRadius: ink.style.squareShapes ? 0 : '9999px',
                backgroundColor: rgbaToCss(isRuled ? look.words : ink.accent),
                flexShrink: 0,
              }}
            />
          )}
          <span
            style={{
              fontFamily: titleTypo.fontFamily,
              fontSize: titleTypo.fontSizePx,
              fontWeight: titleTypo.fontWeight,
              lineHeight: titleTypo.lineHeightCss,
              color: rgbaToCss(isRuled ? ruledTitleColor : ink.primary),
              display: '-webkit-box',
              WebkitLineClamp: 2,
              WebkitBoxOrient: 'vertical',
              overflow: 'hidden',
            }}
          >
            {title}
          </span>
        </span>
        <span
          style={{
            fontFamily: metaTypo.fontFamily,
            fontSize: metaTypo.fontSizePx,
            fontWeight: metaTypo.fontWeight,
            lineHeight: metaTypo.lineHeightCss,
            color: rgbaToCss(isRuled ? ruledMetaColor : ink.secondary),
            display: '-webkit-box',
            WebkitLineClamp: 2,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}
        >
          {meta}
        </span>
      </span>

      {pill && <HomeCardPillView pill={pill} look={look} />}
    </button>
  );
}

interface HomeListRowData {
  readonly id: string;
  readonly mark:
    | { readonly kind: 'time'; readonly text: string }
    | { readonly kind: 'square'; readonly color: RGBA }
    | { readonly kind: 'todo' };
  readonly title: string;
  readonly meta?: string | null;
  readonly now?: boolean;
  readonly help: string;
  readonly onOpen: () => void;
  readonly testId?: string;
}

function HomeList({
  rows,
  look,
  loudCss,
  quietCss,
  hairlineCss,
}: {
  readonly rows: readonly HomeListRowData[];
  readonly look: HomeLook;
  readonly loudCss: string;
  readonly quietCss: string;
  readonly hairlineCss: string;
}): React.ReactElement {
  return (
    <div style={{ display: 'flex', flexDirection: 'column', paddingTop: SPACE.xs }}>
      {rows.map((row, index) => (
        <React.Fragment key={row.id}>
          {index > 0 && <HomeHairline vertical={false} colorCss={hairlineCss} />}
          <HomeListRowView row={row} look={look} loudCss={loudCss} quietCss={quietCss} />
        </React.Fragment>
      ))}
    </div>
  );
}

function HomeListRowView({
  row,
  look,
  loudCss,
  quietCss,
}: {
  readonly row: HomeListRowData;
  readonly look: HomeLook;
  readonly loudCss: string;
  readonly quietCss: string;
}): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const titleTypo = resolveRoleTypography(ink, 'note', row.now ? 600 : 400, 'body');
  const metaTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const timeTypo = resolveRoleTypography(ink, 'small', row.now ? 600 : 400, 'body');
  const squareMark = isSquareMark(ink);

  const spoken = [
    row.mark.kind === 'time' ? row.mark.text : null,
    row.title,
    row.meta ?? null,
  ]
    .filter(Boolean)
    .join(', ');

  return (
    <button
      type="button"
      data-testid={row.testId}
      aria-label={spoken}
      title={row.help}
      onClick={row.onOpen}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="home-focus-ring"
      style={{
        display: 'flex',
        alignItems: 'baseline',
        gap: SPACE.m,
        width: `calc(100% + ${SPACE.s * 2}px)`,
        marginLeft: -SPACE.s,
        marginRight: -SPACE.s,
        paddingLeft: SPACE.s,
        paddingRight: SPACE.s,
        paddingTop: SPACE.m - 2,
        paddingBottom: SPACE.m - 2,
        border: 'none',
        borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
        backgroundColor: hovering ? rgbaToCss(withAlpha(look.words, 0.08)) : 'transparent',
        textAlign: 'left',
        cursor: 'pointer',
        transition: 'background-color 120ms ease-out',
      }}
    >
      {row.mark.kind === 'time' ? (
        <span
          className="woozy-tabular-nums"
          style={{
            width: HOME_SPACE.timeColumn,
            minWidth: HOME_SPACE.timeColumn,
            flexShrink: 0,
            fontFamily: timeTypo.fontFamily,
            fontSize: timeTypo.fontSizePx,
            fontWeight: timeTypo.fontWeight,
            lineHeight: timeTypo.lineHeightCss,
            color: row.now ? loudCss : quietCss,
            whiteSpace: 'nowrap',
          }}
        >
          {row.mark.text}
        </span>
      ) : row.mark.kind === 'square' ? (
        <span
          aria-hidden="true"
          style={{
            display: 'inline-block',
            width: HOME_SPACE.bullet,
            height: HOME_SPACE.bullet,
            backgroundColor: rgbaToCss(row.mark.color),
            flexShrink: 0,
            transform: 'translateY(-1px)',
          }}
        />
      ) : (
        <span
          aria-hidden="true"
          style={{
            display: 'inline-block',
            width: HOME_SPACE.todoCircle,
            height: HOME_SPACE.todoCircle,
            borderRadius: squareMark ? 0 : '9999px',
            border: `${STROKE.outline}px solid ${quietCss}`,
            backgroundColor: 'transparent',
            flexShrink: 0,
            transform: 'translateY(1px)',
          }}
        />
      )}

      <span
        style={{
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.hair,
          flex: 1,
          minWidth: 0,
        }}
      >
        <span
          style={{
            fontFamily: titleTypo.fontFamily,
            fontSize: titleTypo.fontSizePx,
            fontWeight: titleTypo.fontWeight,
            lineHeight: titleTypo.lineHeightCss,
            color: loudCss,
            display: '-webkit-box',
            WebkitLineClamp: 2,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}
        >
          {row.title}
        </span>
        {row.meta && (
          <span
            style={{
              fontFamily: metaTypo.fontFamily,
              fontSize: metaTypo.fontSizePx,
              fontWeight: metaTypo.fontWeight,
              lineHeight: metaTypo.lineHeightCss,
              color: quietCss,
              whiteSpace: 'nowrap',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
            }}
          >
            {row.meta}
          </span>
        )}
      </span>
    </button>
  );
}

// MARK: - Main HomeScreen

export function HomeScreen({
  compact: controlledCompact,
  railed = true,
  customPicture = null,
  now: controlledNow,
  aiHealthAlert,
  onDismissAiHealthAlert,
  smartAutoSort: smartAutoSortProp,
  promoAutoFold: promoAutoFoldProp,
  className,
  style,
}: HomeScreenProps): React.ReactElement {
  const ink = useInk();
  const { reduceTransparency } = useTheme();
  const app = useApp();
  const v14Prefs = getV14Prefs(app.preferences);
  const smartAutoSort = smartAutoSortProp ?? (v14Prefs.smartAutoSort ?? true);
  const promoAutoFold = promoAutoFoldProp ?? (v14Prefs.promoAutoFold ?? true);

  const panelRef = useRef<HTMLDivElement | null>(null);
  const [measuredWidth, setMeasuredWidth] = useState<number>(() =>
    typeof window !== 'undefined' ? window.innerWidth : 1320
  );
  const [liveNow, setLiveNow] = useState<Date>(() => controlledNow ?? new Date());
  const [wallpaper, setWallpaper] = useState<HomeBackdropPicture | null>(null);
  const [customExtremes, setCustomExtremes] = useState<HomePictureExtremes | null>(
    customPicture?.extremes ?? null
  );
  const [hasKeyboardPick, setHasKeyboardPick] = useState(false);

  const now = controlledNow ?? liveNow;
  const is24Hour = app.preferences.clock === 'twentyFourHour';

  // Live minute tick for date, running/next event, and counts (DESIGN.md:187).
  useEffect(() => {
    if (controlledNow) return;
    const id = setInterval(() => setLiveNow(new Date()), 60_000);
    return () => clearInterval(id);
  }, [controlledNow]);

  // Measure the panel after the navigation rail has taken its space.
  useEffect(() => {
    const el = panelRef.current;
    if (!el || typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver((entries) => {
      const entry = entries[0];
      if (!entry) return;
      if (entry.contentRect.width > 0) setMeasuredWidth(entry.contentRect.width);
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  // Measure custom Home picture extremes if provided without precomputed extremes.
  useEffect(() => {
    if (!customPicture) {
      setCustomExtremes(null);
      return;
    }
    if (customPicture.extremes) {
      setCustomExtremes(customPicture.extremes);
      return;
    }
    let alive = true;
    void measureDataUrlExtremes(customPicture.dataUrl).then((res) => {
      if (alive) setCustomExtremes(res.extremes);
    });
    return () => {
      alive = false;
    };
  }, [customPicture]);

  // Fetch Windows desktop wallpaper when no custom picture is set and `homeWallpaper` is on.
  useEffect(() => {
    if (customPicture || !app.uiSettings.homeWallpaper) {
      setWallpaper(null);
      return;
    }
    const platformApi =
      typeof window !== 'undefined' && typeof window.woozy?.platform === 'object'
        ? window.woozy.platform
        : undefined;
    if (!platformApi?.getDesktopWallpaper) return;

    let alive = true;
    const loadWallpaper = async (): Promise<void> => {
      try {
        const res = await platformApi.getDesktopWallpaper();
        if (!alive) return;
        if (!res?.dataUrl) {
          setWallpaper(null);
          return;
        }
        const sampled = await measureDataUrlExtremes(res.dataUrl);
        if (!alive) return;
        setWallpaper({
          dataUrl: res.dataUrl,
          width: sampled.width,
          height: sampled.height,
          extremes: sampled.extremes,
        });
      } catch {
        if (alive) setWallpaper(null);
      }
    };

    void loadWallpaper();
    const onFocus = (): void => {
      void loadWallpaper();
    };
    window.addEventListener('focus', onFocus);
    return () => {
      alive = false;
      window.removeEventListener('focus', onFocus);
    };
  }, [customPicture, app.uiSettings.homeWallpaper]);

  const activePicture: HomeBackdropPicture | null = customPicture ?? wallpaper;
  const pictureExtremes: HomePictureExtremes | null = customPicture
    ? customExtremes ?? { bright: WHITE, dark: BLACK }
    : wallpaper?.extremes ?? null;

  // Enforce WCAG >= 4.5:1 contrast via HomeContrast (`makeHomeLook`) for every theme, accent, and picture!
  const look = useHomeLook(pictureExtremes);

  const compact =
    controlledCompact !== undefined
      ? controlledCompact
      : measuredWidth < ROOT_LAYOUT.compactBreakpoint;

  const content = useMemo(
    () =>
      buildV14HomeSnapshot({
        now,
        rows: app.mailRows,
        events: app.calendarEvents,
        hiddenCalendarIds: app.hiddenCalendarIds,
        projects: app.projects,
        todayTasks: app.todayTasks,
        followUps: app.followUps,
        smartAutoSort,
        promoAutoFold,
      }),
    [
      now,
      app.mailRows,
      app.calendarEvents,
      app.hiddenCalendarIds,
      app.projects,
      app.todayTasks,
      app.followUps,
      smartAutoSort,
      promoAutoFold,
    ]
  );

  const nextEvent = useMemo(() => {
    const hiddenSet = new Set(app.hiddenCalendarIds);
    const visibleEvents = app.calendarEvents.filter((e) => !hiddenSet.has(e.calendarId));
    return computeHomeNextEvent(visibleEvents, now, is24Hour);
  }, [app.calendarEvents, app.hiddenCalendarIds, now, is24Hour]);

  // Clamp homeSelectedIndex whenever cards shrink.
  useEffect(() => {
    if (content.cards.length === 0) {
      setHasKeyboardPick(false);
      if (app.homeSelectedIndex !== 0) app.setHomeSelectedIndex(0);
    } else if (app.homeSelectedIndex >= content.cards.length) {
      app.setHomeSelectedIndex(content.cards.length - 1);
    }
  }, [content.cards.length, app]);

  // Keep latest state in a ref so the window keydown listener never misses keystrokes during React 18 passive-effect re-binds.
  const keyNavRef = useRef({
    app,
    cards: content.cards,
    hasKeyboardPick,
  });
  keyNavRef.current = {
    app,
    cards: content.cards,
    hasKeyboardPick,
  };

  // Keyboard navigation on Home: J/K/ArrowUp/ArrowDown, Enter opens in Mail, Esc clears pick then goes to Mail.
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent): void => {
      const { app: curApp, cards, hasKeyboardPick: curPick } = keyNavRef.current;
      if (curApp.activePlace !== 'home') return;
      if (event.defaultPrevented) return;
      if (isImeComposing(event) || isTypingTarget(event.target)) return;
      if (event.ctrlKey || event.metaKey || event.altKey) return;
      if (
        curApp.commandBarOpen ||
        curApp.shortcutsOpen ||
        curApp.settingsOpen ||
        curApp.accountsModalOpen ||
        curApp.composeOpen ||
        curApp.ftueOpen ||
        curApp.linkWarning !== null
      ) {
        return;
      }

      const key = event.key;
      const lower = key.toLowerCase();

      if (lower === 'j' || key === 'ArrowDown') {
        if (cards.length === 0) return;
        event.preventDefault();
        if (!curPick) {
          setHasKeyboardPick(true);
          curApp.setHomeSelectedIndex(0);
        } else {
          curApp.setHomeSelectedIndex((prev) => Math.min(cards.length - 1, prev + 1));
        }
        return;
      }

      if (lower === 'k' || key === 'ArrowUp') {
        if (cards.length === 0) return;
        event.preventDefault();
        if (!curPick) {
          setHasKeyboardPick(true);
          curApp.setHomeSelectedIndex(cards.length - 1);
        } else {
          curApp.setHomeSelectedIndex((prev) => Math.max(0, prev - 1));
        }
        return;
      }

      if (key === 'Enter' && curPick && cards.length > 0) {
        const targetEl = event.target as HTMLElement | null;
        if (
          typeof targetEl?.closest === 'function' &&
          targetEl.closest(
            'button, a, [role="button"], [role="tab"], [role="radio"], [role="menuitem"], [role="option"], [role="switch"]'
          )
        ) {
          return;
        }
        const picked = cards[curApp.homeSelectedIndex];
        if (picked) {
          event.preventDefault();
          void curApp.openThreadInMail(picked.id);
        }
        return;
      }

      if (lower === 'c') {
        event.preventDefault();
        curApp.openCompose();
        return;
      }

      if (lower === 'r' && curPick && cards.length > 0) {
        const picked = cards[curApp.homeSelectedIndex];
        if (picked) {
          event.preventDefault();
          void curApp.openThreadInMail(picked.id).then(() => {
            curApp.startReply(picked.id);
          });
        }
        return;
      }

      if (key === 'Escape') {
        event.preventDefault();
        if (curPick) {
          setHasKeyboardPick(false);
        } else {
          curApp.setActivePlace('mail');
        }
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, []);

  const loudCss = rgbaToCss(withAlpha(look.words, look.words.a * HOME_LOOK_CONSTANTS.loud));
  const quietCss = rgbaToCss(withAlpha(look.words, look.words.a * HOME_LOOK_CONSTANTS.quiet));
  const hairlineCss = rgbaToCss(withAlpha(look.words, look.words.a * HOME_LOOK_CONSTANTS.hairline));
  const ringCss = rgbaToCss(withAlpha(look.words, 0.9));

  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemiboldTypo = resolveRoleTypography(ink, 'note', 600, 'body');
  const displayFont = resolveFontStack(ink, 'display');
  // At laptop widths move the date above the requests to give them more room.
  const summaryAbove = compact || measuredWidth < 1000;
  const dateSize = summaryAbove ? Math.min(HOME_TYPE.dateNarrow, 34) : Math.min(HOME_TYPE.date, 56);
  const innerPanelWidth = Math.max(320, measuredWidth - HOME_SPACE.panel * 2);
  const leftColAvailWidth = summaryAbove
    ? Math.max(180, (measuredWidth - SPACE.xl * 2) * 0.6)
    : Math.max(140, innerPanelWidth * 0.22 - HOME_SPACE.panel / 2);
  const displayScale = Math.max(0.9, ink.style.display.scale * ink.face.sizeScale);
  const monthCharWidthFactor = ink.style.display.uppercase ? 0.8 : 0.68;
  const monthSize = Math.min(
    dateSize,
    Math.max(
      24,
      Math.floor((leftColAvailWidth - 6) / (Math.max(4, content.month.length) * monthCharWidthFactor * displayScale))
    )
  );
  const dateTracking =
    ink.style.display.tracking !== null
      ? ink.style.display.tracking * monthSize * ink.style.display.scale
      : -1;
  const figureTracking =
    ink.style.display.tracking !== null
      ? ink.style.display.tracking * HOME_TYPE.figure * ink.style.display.scale
      : -0.5;

  // Build right-column lists with exact Swift HomeContent semantics.
  const calendarRows = useMemo<HomeListRowData[]>(() => {
    const nowMs = now.getTime();
    return content.events.map((ev) => {
      const startDate = new Date(ev.start);
      const endDate = new Date(ev.end);
      const running = !ev.isAllDay && startDate.getTime() <= nowMs && endDate.getTime() > nowMs;
      const timeLabel = ev.isAllDay
        ? 'All day'
        : running
          ? 'now'
          : shortEventClock(startDate, is24Hour);
      return {
        id: ev.id,
        testId: `home-event-${ev.id}`,
        mark: { kind: 'time', text: timeLabel },
        title: ev.title,
        meta: ev.isAllDay ? null : `Until ${shortEventClock(endDate, is24Hour)}`,
        now: running,
        help: 'Open in the calendar',
        onOpen: () => app.openEventInCalendar(ev.id),
      };
    });
  }, [content.events, now, is24Hour, app]);

  const projectRows = useMemo<HomeListRowData[]>(() => {
    const out: HomeListRowData[] = [];
    for (const project of content.projects) {
      const lead = resolveProjectLead(project, app.projectDetails[project.id]);
      if (!lead) continue;
      out.push({
        id: `project-${project.id}`,
        testId: `home-project-${project.id}`,
        mark: { kind: 'square', color: resolveProjectSquareColor(ink, project) },
        title: lead.title,
        meta: lead.meta,
        help: 'Open the project',
        onOpen: () => app.openProjectInTasks(project.id),
      });
      if (out.length >= HOME_CAPS.projects) break;
    }
    return out;
  }, [content.projects, app.projectDetails, ink, app]);

  const todoRows = useMemo<HomeListRowData[]>(() => {
    return content.todos.map((task: TodoTask) => ({
      id: `todo-${task.id}`,
      testId: `home-todo-${task.id}`,
      mark: { kind: 'todo' },
      title: task.title,
      meta: task.dueTime
        ? `Due ${formatClock24ToLabel(task.dueTime, is24Hour)}`
        : 'Due today',
      help: 'Open Tasks',
      // Never ticks a task from Home; opens Tasks screen only (DESIGN.md:185 & CONTRACT.md).
      onOpen: () => app.setActivePlace('tasks'),
    }));
  }, [content.todos, is24Hour, app]);

  const readingRows = useMemo<HomeListRowData[]>(() => {
    return content.reading.map((row) => ({
      id: row.id,
      testId: `home-reading-${row.id}`,
      mark: { kind: 'square', color: accountDot(ink, row.account.colorIndex) },
      // Reading rows always show sender name + subject/time, NEVER an ask (DESIGN.md:184).
      title: senderDisplayName(row),
      meta: `${row.thread.subject} · ${formatRowTime(row.thread.lastDate, now, is24Hour)}`,
      help: 'Open in Mail',
      onOpen: () => {
        void app.openThreadInMail(row.id);
      },
    }));
  }, [content.reading, ink, now, is24Hour, app]);

  const waitingReplyRows = useMemo<HomeListRowData[]>(() => {
    return content.waitingReplies.map((row) => {
      const followUp = app.followUps[row.id] ?? row.followUp;
      const dueWords = followUp ? formatSnoozeUntil(followUp.due, now, is24Hour) : null;
      const recipient =
        row.thread.messages[row.thread.messages.length - 1]?.to[0]?.displayName ||
        row.thread.messages[row.thread.messages.length - 1]?.to[0]?.name ||
        senderDisplayName(row);
      return {
        id: `waiting-${row.id}`,
        testId: `home-waiting-reply-${row.id}`,
        mark: { kind: 'square', color: accountDot(ink, row.account.colorIndex) },
        title: row.thread.subject || recipient,
        meta: dueWords ? `${recipient} · Follow up ${dueWords}` : `${recipient} · Waiting on reply`,
        help: 'Open in Mail',
        onOpen: () => {
          void app.openThreadInMail(row.id);
        },
      };
    });
  }, [content.waitingReplies, app, ink, now, is24Hour]);

  const accountErrorEntries = useMemo(
    () => Object.entries(app.accountErrors),
    [app.accountErrors]
  );

  const handleOpenNextEvent = useCallback(() => {
    if (nextEvent.eventId) {
      app.openEventInCalendar(nextEvent.eventId);
    } else {
      app.goToCalendarToday();
      app.setActivePlace('calendar');
    }
  }, [nextEvent.eventId, app]);

  const handleOpenMoreNeeding = useCallback(() => {
    app.setMailFilter('all');
    app.setActivePlace('mail');
  }, [app]);

  const showTodosSection = app.preferences.showsTasks && todoRows.length > 0;

  const uiToasts = useMemo<UiToastItem[]>(
    () =>
      app.visibleToasts
        .slice()
        .reverse()
        .map((t) => ({
          id: String(t.id),
          text: t.text,
          action: t.action,
          extra: t.extra,
          countdownMs: t.countdown ? t.durationMs : undefined,
          onAction: t.action ? () => app.triggerToastAction(t.id) : undefined,
          onExtra: t.extra ? () => app.triggerToastExtra(t.id) : undefined,
        })),
    [app]
  );

  const leftColumn = (
    <section
      aria-label="Today"
      data-testid="home-column-left"
      style={{
        display: 'flex',
        flexDirection: summaryAbove ? 'row' : 'column',
        alignItems: 'flex-start',
        width: summaryAbove ? '100%' : '22%',
        paddingRight: summaryAbove ? 0 : HOME_SPACE.panel / 2,
        gap: summaryAbove ? SPACE.xl : 0,
        flexShrink: 0,
        boxSizing: 'border-box',
      }}
    >
      <div style={{ minWidth: 0, width: summaryAbove ? '60%' : '100%' }}>
        <HomeLabel text="Today" quietCss={quietCss} />

        <div
          aria-label={`${content.month} ${content.day}`}
          className="woozy-role-display woozy-crt-glow"
          style={{
            display: 'flex',
            flexDirection: summaryAbove ? 'row' : 'column',
            gap: summaryAbove ? SPACE.s : 0,
            marginTop: summaryAbove ? SPACE.s : SPACE.l,
            fontFamily: displayFont,
            fontSize: dateSize,
            fontWeight: 800,
            lineHeight: 0.96,
            letterSpacing: dateTracking,
            color: loudCss,
            maxWidth: '100%',
          }}
        >
          <span
            data-testid="home-month-heading"
            style={{
              fontSize: monthSize,
              lineHeight: 1.02,
              whiteSpace: 'nowrap',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
            }}
          >
            {content.month}
          </span>
          <span className="woozy-tabular-nums">{content.day}</span>
        </div>

        <p
          style={{
            margin: 0,
            marginTop: SPACE.s,
            fontFamily: bodyTypo.fontFamily,
            fontSize: bodyTypo.fontSizePx,
            fontWeight: bodyTypo.fontWeight,
            lineHeight: bodyTypo.lineHeightCss,
            color: quietCss,
          }}
        >
          {content.dateLine}
        </p>

        <p
          data-testid="home-summary-sentence"
          style={{
            margin: 0,
            marginTop: summaryAbove ? SPACE.m : SPACE.xl,
            fontFamily: bodyTypo.fontFamily,
            fontSize: bodyTypo.fontSizePx,
            fontWeight: bodyTypo.fontWeight,
            lineHeight: bodyTypo.lineHeightCss,
            color: loudCss,
          }}
        >
          {content.sentence}
        </p>

        {(app.status.isOffline || accountErrorEntries.length > 0) && (
          <button
            type="button"
            data-testid="home-sync-cue"
            onClick={() => app.setAccountsModalOpen(true)}
            className="home-focus-ring"
            style={{
              marginTop: SPACE.m,
              padding: 0,
              border: 'none',
              background: 'transparent',
              textAlign: 'left',
              cursor: 'pointer',
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: quietCss,
              textDecoration: accountErrorEntries.length > 0 ? 'underline' : 'none',
              textUnderlineOffset: 3,
            }}
          >
            {app.status.isOffline
              ? 'Offline — showing saved mail.'
              : `${accountErrorEntries.length === 1 ? '1 account needs attention.' : `${accountErrorEntries.length} accounts need attention.`}`}
          </button>
        )}
      </div>
      {!summaryAbove && <div style={{ flex: 1, minHeight: SPACE.xl }} />}

      {/* Anchored bottom Next / On now / Clear event block clickable to Calendar */}
      <button
        type="button"
        data-testid="home-next-block"
        title="Open the calendar on today"
        aria-label={`${nextEvent.label} ${nextEvent.figure}, ${nextEvent.title}`}
        onClick={handleOpenNextEvent}
        className="home-focus-ring"
        style={{
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'flex-start',
          gap: SPACE.xs,
          padding: 0,
          border: 'none',
          borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
          background: 'transparent',
          textAlign: 'left',
          cursor: 'pointer',
          maxWidth: '100%',
        }}
      >
        <HomeLabel text={nextEvent.label === 'Today' ? 'Calendar' : nextEvent.label} quietCss={quietCss} />
        <span
          className="woozy-role-display woozy-tabular-nums woozy-crt-glow"
          style={{
            fontFamily: displayFont,
            fontSize: summaryAbove ? 30 : HOME_TYPE.figure,
            fontWeight: 800,
            lineHeight: 1.05,
            letterSpacing: figureTracking,
            color: loudCss,
            whiteSpace: 'nowrap',
          }}
        >
          {nextEvent.figure}
        </span>
        <span
          style={{
            fontFamily: bodyTypo.fontFamily,
            fontSize: bodyTypo.fontSizePx,
            fontWeight: bodyTypo.fontWeight,
            lineHeight: bodyTypo.lineHeightCss,
            color: loudCss,
            display: '-webkit-box',
            WebkitLineClamp: 2,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
          }}
        >
          {nextEvent.title}
        </span>
      </button>
    </section>
  );

  const middleColumn = (
    <section
      aria-label="Needs you"
      data-testid="home-column-middle"
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'flex-start',
        gap: HOME_SPACE.cardGap,
        width: compact ? '100%' : summaryAbove ? '60%' : '50%',
        paddingLeft: summaryAbove ? 0 : HOME_SPACE.panel / 2,
        paddingRight: compact ? 0 : HOME_SPACE.panel / 2,
        minWidth: 0,
        flexShrink: 0,
        boxSizing: 'border-box',
      }}
    >
      {/* No count pill here: count is stated once in the left summary sentence (DESIGN.md:183). */}
      <HomeLabel text="Needs you" quietCss={quietCss} style={{ paddingBottom: SPACE.s }} />

      <AIHealthAlertBanner
        variant="home"
        homeLook={look}
        alert={aiHealthAlert}
        onDismiss={onDismissAiHealthAlert}
        style={{ width: '100%', boxSizing: 'border-box' }}
      />

      {app.accounts.length === 0 && !app.isBootstrapping && content.cards.length === 0 ? (
        <div
          data-testid="home-onboarding-cue"
          style={{
            width: '100%',
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'flex-start',
            gap: SPACE.m,
            padding: `${SPACE.l}px`,
            borderRadius: ink.style.squareShapes ? 0 : ink.radius.card,
            backgroundColor:
              ink.style.cards === 'ruled'
                ? 'transparent'
                : rgbaToCss(look.card),
            border:
              ink.style.cards === 'ruled'
                ? `var(--ink-hairline) solid ${hairlineCss}`
                : undefined,
          }}
        >
          <p
            style={{
              margin: 0,
              fontFamily: bodyTypo.fontFamily,
              fontSize: bodyTypo.fontSizePx,
              fontWeight: 600,
              lineHeight: bodyTypo.lineHeightCss,
              color: ink.style.cards === 'ruled' ? loudCss : rgbaToCss(ink.primary),
            }}
          >
            Welcome to Woozy Mail.
          </p>
          <p
            style={{
              margin: 0,
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: ink.style.cards === 'ruled' ? quietCss : rgbaToCss(ink.secondary),
            }}
          >
            Connect an email account to see who needs you today.
          </p>
          <button
            type="button"
            data-testid="home-connect-account-btn"
            onClick={() => app.setAccountsModalOpen(true)}
            className="home-focus-ring"
            style={{
              padding: `${SPACE.s}px ${SPACE.m}px`,
              border: 'none',
              borderRadius: ink.style.squareShapes ? 0 : ink.radius.control,
              backgroundColor: rgbaToCss(ink.accent),
              color: rgbaToCss(ink.onAccent),
              fontFamily: noteSemiboldTypo.fontFamily,
              fontSize: noteSemiboldTypo.fontSizePx,
              fontWeight: 600,
              cursor: 'pointer',
            }}
          >
            Connect account
          </button>
        </div>
      ) : content.cards.length === 0 ? (
        <div style={{ width: '100%' }}>
          <p
            style={{
              margin: 0,
              fontFamily: bodyTypo.fontFamily,
              fontSize: bodyTypo.fontSizePx,
              fontWeight: bodyTypo.fontWeight,
              lineHeight: bodyTypo.lineHeightCss,
              color: loudCss,
            }}
          >
            Nobody is waiting on you.
          </p>

          {readingRows.length > 0 && (
            <div style={{ marginTop: SPACE.xl }}>
              <HomeLabel text="Just for reading" quietCss={quietCss} />
              <HomeList
                rows={readingRows}
                look={look}
                loudCss={loudCss}
                quietCss={quietCss}
                hairlineCss={hairlineCss}
              />
            </div>
          )}

          {waitingReplyRows.length > 0 && (
            <div data-testid="home-waiting-reply-section" style={{ marginTop: SPACE.xl }}>
              <HomeLabel text="Waiting reply" quietCss={quietCss} />
              <HomeList
                rows={waitingReplyRows}
                look={look}
                loudCss={loudCss}
                quietCss={quietCss}
                hairlineCss={hairlineCss}
              />
            </div>
          )}
        </div>
      ) : (
        <>
          {content.cards.map((row, idx) => (
            <HomeCardView
              key={row.id}
              row={row}
              look={look}
              now={now}
              is24Hour={is24Hour}
              hasDraft={Boolean(app.parkedDrafts[row.id] || app.predrafts[row.id])}
              smartAutoSort={smartAutoSort}
              picked={hasKeyboardPick && app.homeSelectedIndex === idx}
              onOpen={() => {
                void app.openThreadInMail(row.id);
              }}
            />
          ))}

          {content.more > 0 && (
            <button
              type="button"
              data-testid="home-more-button"
              title="Open Mail"
              onClick={handleOpenMoreNeeding}
              className="home-focus-ring"
              style={{
                marginTop: SPACE.xs,
                padding: `${SPACE.xs}px 0`,
                border: 'none',
                borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
                background: 'transparent',
                fontFamily: noteSemiboldTypo.fontFamily,
                fontSize: noteSemiboldTypo.fontSizePx,
                fontWeight: noteSemiboldTypo.fontWeight,
                lineHeight: noteSemiboldTypo.lineHeightCss,
                color: quietCss,
                cursor: 'pointer',
              }}
            >
              {`${content.more} more`}
            </button>
          )}

          {waitingReplyRows.length > 0 && (
            <div
              data-testid="home-waiting-reply-section"
              style={{ width: '100%', marginTop: SPACE.l }}
            >
              <HomeLabel text="Waiting reply" quietCss={quietCss} />
              <HomeList
                rows={waitingReplyRows}
                look={look}
                loudCss={loudCss}
                quietCss={quietCss}
                hairlineCss={hairlineCss}
              />
            </div>
          )}
        </>
      )}
    </section>
  );

  const rightColumn = (
    <section
      aria-label="Calendar and projects"
      data-testid="home-column-right"
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'stretch',
        width: compact ? '100%' : summaryAbove ? '40%' : '28%',
        flex: compact ? '0 0 auto' : 1,
        paddingLeft: compact ? 0 : HOME_SPACE.panel / 2,
        minWidth: 0,
        boxSizing: 'border-box',
      }}
    >
      {/* Calendar today */}
      <HomeLabel text="Calendar today" quietCss={quietCss} />
      {calendarRows.length === 0 ? (
        <p
          style={{
            margin: 0,
            marginTop: SPACE.m,
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            fontWeight: noteTypo.fontWeight,
            lineHeight: noteTypo.lineHeightCss,
            color: quietCss,
          }}
        >
          Nothing on today.
        </p>
      ) : (
        <HomeList
          rows={calendarRows}
          look={look}
          loudCss={loudCss}
          quietCss={quietCss}
          hairlineCss={hairlineCss}
        />
      )}

      {/* Projects */}
      {app.preferences.showsTasks && (
        <div style={{ marginTop: SPACE.xl }}>
          <HomeLabel text="Projects" quietCss={quietCss} />
          {projectRows.length === 0 ? (
            <p
              style={{
                margin: 0,
                marginTop: SPACE.m,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                fontWeight: noteTypo.fontWeight,
                lineHeight: noteTypo.lineHeightCss,
                color: quietCss,
              }}
            >
              Nothing can start.
            </p>
          ) : (
            <HomeList
              rows={projectRows}
              look={look}
              loudCss={loudCss}
              quietCss={quietCss}
              hairlineCss={hairlineCss}
            />
          )}
        </div>
      )}

      {/* To do today (shown when room permits; clicking opens Tasks and never ticks) */}
      {showTodosSection && (
        <div style={{ marginTop: SPACE.xl }}>
          <HomeLabel text="To do today" quietCss={quietCss} />
          <HomeList
            rows={todoRows}
            look={look}
            loudCss={loudCss}
            quietCss={quietCss}
            hairlineCss={hairlineCss}
          />
        </div>
      )}
    </section>
  );

  const sheetGap = ROOT_LAYOUT.sheetGap;
  const blurPx = activePicture && (activePicture.width ?? 1920) < 900 ? 28 : 6;
  const showTextures = !ink.increaseContrast && !reduceTransparency;

  return (
    <div
      className={className}
      style={{
        display: 'flex',
        flex: 1,
        minWidth: 0,
        minHeight: 0,
        paddingTop: railed ? sheetGap : 0,
        paddingLeft: railed ? 0 : sheetGap,
        paddingRight: sheetGap,
        paddingBottom: sheetGap,
        ...style,
      }}
    >
      {/* Scoped white focus ring rule for interactive items on Home's deep panel */}
      <style>{`
        .home-focus-ring:focus-visible {
          outline: ${STROKE.ring}px solid ${ringCss};
          outline-offset: 2px;
        }
      `}</style>

      <div
        ref={panelRef}
        data-testid="home-panel"
        data-compact={compact ? 'true' : 'false'}
        style={{
          position: 'relative',
          flex: 1,
          minWidth: 0,
          minHeight: 0,
          display: 'flex',
          flexDirection: 'column',
          borderRadius: ink.style.squareShapes ? 0 : ink.radius.sheet,
          border: `${ink.sheet.edgeWidth}px solid ${rgbaToCss(ink.sheet.edge)}`,
          boxShadow: shadowsToCss(ink.sheet.shadows),
          overflow: 'hidden',
          backgroundImage: `linear-gradient(135deg, ${rgbaToCss(look.ground)}, ${rgbaToCss(look.deep)})`,
          backgroundColor: rgbaToCss(look.ground),
        }}
      >
        {/* Backdrop layers: optional custom picture / Windows desktop wallpaper darkened + HomeContrast veil */}
        {activePicture && (
          <div
            aria-hidden="true"
            data-testid="home-picture-backdrop"
            style={{
              position: 'absolute',
              inset: 0,
              pointerEvents: 'none',
              overflow: 'hidden',
            }}
          >
            <div
              className="woozy-picture-treated"
              style={{
                width: '100%',
                height: '100%',
              }}
            >
              <img
                src={activePicture.dataUrl}
                alt=""
                style={{
                  width: '100%',
                  height: '100%',
                  objectFit: 'cover',
                  filter: `blur(${blurPx}px)`,
                  transform: 'scale(1.06)',
                }}
              />
            </div>
            {/* Darken image first so veil stays light (HomeLook.swift:497) */}
            <div
              style={{
                position: 'absolute',
                inset: 0,
                backgroundColor: rgbaToCss(rgba(look.darken, look.darken, look.darken, 1)),
                mixBlendMode: 'multiply',
              }}
            />
            {/* Flat contrast-verified veil (HomeContrast guaranteed >= 4.5:1) */}
            <div
              style={{
                position: 'absolute',
                inset: 0,
                backgroundColor: rgbaToCss(withAlpha(look.veil, look.veilOpacity)),
              }}
            />
            {showTextures && ink.style.grain > 0 && <div className="woozy-film-grain" />}
            {showTextures && ink.style.halftone > 0 && <div className="woozy-halftone" />}
          </div>
        )}

        {/* One scroll surface keeps the calendar, projects and to-dos reachable at every height. */}
        <div
          style={{
            position: 'relative',
            zIndex: 2,
            flex: 1,
            minHeight: 0,
            padding: summaryAbove ? SPACE.xl : HOME_SPACE.panel,
            overflowY: 'auto',
            overflowX: 'hidden',
          }}
        >
          <div style={{
            display: 'flex', flexDirection: summaryAbove ? 'column' : 'row',
            minHeight: '100%', gap: summaryAbove ? SPACE.xl : 0,
          }}>
            {leftColumn}
            <HomeHairline vertical={!summaryAbove} colorCss={hairlineCss} />
            <div style={summaryAbove ? {
              display: 'flex', flexDirection: compact ? 'column' : 'row', gap: compact ? SPACE.xl : 0,
            } : { display: 'contents' }}>
              {middleColumn}
              <HomeHairline vertical={!compact} colorCss={hairlineCss} />
              {rightColumn}
            </div>
          </div>
        </div>

        {/* Active toast stack anchored bottom-center inside Home panel (hidden while a modal overlay is open) */}
        {!app.ftueOpen &&
          !app.settingsOpen &&
          !app.accountsModalOpen &&
          !app.shortcutsOpen &&
          !app.commandBarOpen &&
          !app.composeOpen &&
          app.linkWarning === null && (
            <ToastStack toasts={uiToasts} maxVisible={1} bottomPadding={SPACE.xl + sheetGap} />
          )}
      </div>
    </div>
  );
}
