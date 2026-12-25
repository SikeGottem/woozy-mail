// "Clear the pile" under Today's tasks: a quiet "12 in the pile" line that opens one untouched, undated task at a time with Today, Pick a day, Ideas and Drop. Nothing moves without a click, and each move can be undone.
import React, { useEffect, useRef, useState } from 'react';
import { Chip, IconButton, MailIcon, TextButton } from '../ui';
import { useApp } from '../../state/AppContext';
import { rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import { resolveRoleTypography } from '../../theme/themes';
import { HEIGHT, ICON_SIZE, SPACE } from '../../theme/types';
import type { TodoTask } from '../../types/models';
import { addLocalDays, formatIsoDate } from '../../utils/dateParser';
import {
  PILE_HELP,
  pileLeft,
  pileLineWords,
  pileMovedWords,
  pileWaitsWords,
  shortTitle,
  untouchedWords,
} from './pile';

/** The tasks the pass set out with, in order, and where it has got to. */
interface PilePass {
  readonly ids: readonly number[];
  readonly index: number;
}

type PileChoice = { kind: 'day'; day: string } | { kind: 'ideas' } | { kind: 'drop' };

export interface ClearPileProps {
  /** The margin the list's circles sit in; the words start on its far side. */
  readonly margin: number;
}

// Lives in components, not in a screen's folder: the mail and calendar screens both use it, and each screen folder is built as its own
// chunk, so importing one from the other can leave the packaged app unable to start.
const NOTHING_CLEARED: ReadonlySet<number> = new Set();

export function ClearPile({ margin }: ClearPileProps): React.ReactElement | null {
  const ink = useInk();
  const { bridge, taskPile, pushToast } = useApp();
  const [pass, setPass] = useState<PilePass | null>(null);
  const [picking, setPicking] = useState(false);
  const [pickedDay, setPickedDay] = useState('');
  /** Dealt with here, until the bridge's pile comes back without them. */
  const [cleared, setCleared] = useState<ReadonlySet<number>>(NOTHING_CLEARED);
  const [putBack, setPutBack] = useState<readonly TodoTask[]>([]);
  /** Read by an Undo clicked later: a task is only put back while the pass is open. */
  const isOpen = useRef(false);
  isOpen.current = pass !== null;

  useEffect(() => {
    const listed = new Set(taskPile.map((t) => t.id));
    setCleared((prev) => {
      const still = [...prev].filter((id) => listed.has(id));
      return still.length === prev.size ? prev : new Set(still);
    });
  }, [taskPile]);

  const left = pileLeft(taskPile, putBack, cleared);
  const byId = new Map(left.map((t) => [t.id, t]));
  const taskId = pass?.ids.slice(pass.index).find((id) => byId.has(id));
  const task = taskId === undefined ? null : byId.get(taskId) ?? null;

  const close = (): void => {
    setPass(null);
    setPicking(false);
    setPutBack([]);
  };

  // Nothing left ahead: the pass closes and the line says what was skipped.
  const finished = pass !== null && task === null;
  useEffect(() => {
    if (finished) close();
  }, [finished]);

  const open = (): void => {
    setPicking(false);
    setPass({ ids: left.map((t) => t.id), index: 0 });
  };

  const goPast = (id: number): void => {
    setPicking(false);
    setPass((p) => (p ? { ...p, index: Math.max(p.index, p.ids.indexOf(id) + 1) } : p));
  };

  const backTo = (id: number): void => {
    setCleared((prev) => new Set([...prev].filter((x) => x !== id)));
    setPass((p) => (p && p.ids.includes(id) ? { ...p, index: Math.min(p.index, p.ids.indexOf(id)) } : p));
  };

  const undo = async (item: TodoTask, changeId: string): Promise<void> => {
    try {
      await bridge.tasks.undo(changeId);
      if (isOpen.current) setPutBack((prev) => [...prev.filter((t) => t.id !== item.id), item]);
      backTo(item.id);
    } catch (err) {
      pushToast({ text: `Couldn't undo. ${reason(err)}`, tone: 'failed' });
    }
  };

  /** Only from a click. The pass goes on at once; a refusal brings the task back with the list's own words. */
  const clear = async (item: TodoTask, choice: PileChoice): Promise<void> => {
    setCleared((prev) => new Set(prev).add(item.id));
    goPast(item.id);
    try {
      let changeId: string | null = null;
      let words: string;
      if (choice.kind === 'day') {
        const res = await bridge.tasks.update({ taskId: item.id, dueDate: choice.day });
        changeId = res.changeId ?? null;
        words = pileMovedWords(choice.day, item.title, new Date());
      } else if (choice.kind === 'ideas') {
        const res = await bridge.tasks.update({ taskId: item.id, isIdea: true });
        changeId = res.changeId ?? null;
        words = `Ideas: ${shortTitle(item.title)}`;
      } else {
        const res = await bridge.tasks.softArchive(item.id);
        changeId = res.changeId;
        words = res.mode === 'waitsForYes' ? pileWaitsWords(item.title) : `Dropped: ${shortTitle(item.title)}`;
      }
      setPutBack((prev) => prev.filter((t) => t.id !== item.id));
      const change = changeId;
      pushToast({
        text: words,
        tone: 'done',
        action: change ? 'Undo' : undefined,
        onAction: change ? () => void undo(item, change) : undefined,
      });
    } catch (err) {
      backTo(item.id);
      pushToast({
        text: `${choice.kind === 'drop' ? "Couldn't drop it." : "Couldn't move it."} ${reason(err)}`,
        tone: 'failed',
      });
    }
  };

  const note = resolveRoleTypography(ink, 'note', 400, 'body');
  const strong = resolveRoleTypography(ink, 'body', 500, 'body');
  const noteStyle: React.CSSProperties = {
    fontFamily: note.fontFamily,
    fontSize: note.fontSizePx,
    lineHeight: note.lineHeightCss,
    color: rgbaToCss(ink.secondary),
  };

  if (!task || !pass) {
    if (left.length === 0) return null;
    return (
      <button
        type="button"
        data-testid="pile-line"
        title={PILE_HELP}
        aria-label={`${pileLineWords(left.length)}. ${PILE_HELP}`}
        onClick={open}
        className="woozy-focusable"
        style={{
          ...noteStyle,
          display: 'flex',
          alignItems: 'center',
          width: '100%',
          minHeight: HEIGHT.compact,
          padding: 0,
          border: 'none',
          background: 'transparent',
          cursor: 'pointer',
          textAlign: 'left',
        }}
      >
        <span aria-hidden style={{ width: margin, display: 'inline-flex', justifyContent: 'center', flexShrink: 0 }}>
          <MailIcon icon="square.stack" size={ICON_SIZE.inline} />
        </span>
        <span>{pileLineWords(left.length)}</span>
        <span aria-hidden style={{ display: 'inline-flex', marginLeft: SPACE.xs }}>
          <MailIcon icon="chevron.right" size={10} />
        </span>
      </button>
    );
  }

  const today = formatIsoDate(new Date());
  const at = pass.ids.indexOf(task.id) + 1;
  return (
    <div
      role="group"
      aria-label={`Clear the pile: ${task.title}`}
      data-testid="pile-pass"
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'flex-start',
        gap: SPACE.xs,
        marginRight: SPACE.s,
        marginBottom: SPACE.xs,
        padding: `${SPACE.s}px ${SPACE.s}px ${SPACE.s}px ${margin}px`,
        borderRadius: ink.radius.control,
        backgroundColor: rgbaToCss(ink.wash),
      }}
    >
      <div style={{ ...noteStyle, display: 'flex', alignItems: 'center', width: '100%' }}>
        <span style={{ flex: 1, minWidth: 0, fontVariantNumeric: 'tabular-nums' }}>
          {untouchedWords(task.untouchedDays)}
          {pass.ids.length > 1 ? `  ·  ${at} of ${pass.ids.length}` : ''}
        </span>
        <IconButton icon="xmark" label="Close clear the pile" help="Close" onClick={close} />
      </div>
      <span
        style={{
          fontFamily: strong.fontFamily,
          fontSize: strong.fontSizePx,
          lineHeight: strong.lineHeightCss,
          fontWeight: 500,
          color: rgbaToCss(ink.primary),
          overflowWrap: 'anywhere',
        }}
      >
        {task.title}
      </span>
      {task.project && <span style={noteStyle}>{task.project}</span>}
      <div style={{ display: 'flex', flexWrap: 'wrap', columnGap: SPACE.m, rowGap: SPACE.hair }}>
        <Chip title="Today" onClick={() => void clear(task, { kind: 'day', day: today })} />
        <Chip
          title="Pick a day"
          on={picking}
          onClick={() => {
            setPickedDay(formatIsoDate(addLocalDays(new Date(), 1)));
            setPicking((v) => !v);
          }}
        />
        <Chip title="Ideas" onClick={() => void clear(task, { kind: 'ideas' })} />
        <Chip title="Drop" onClick={() => void clear(task, { kind: 'drop' })} />
      </div>
      {picking && (
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
          <input
            type="date"
            aria-label="Day"
            min={today}
            value={pickedDay}
            onChange={(e) => setPickedDay(e.target.value)}
            style={{
              height: HEIGHT.compact,
              padding: '0 8px',
              borderRadius: ink.radius.compact,
              border: `1px solid ${rgbaToCss(ink.rule)}`,
              backgroundColor: rgbaToCss(ink.paper),
              color: rgbaToCss(ink.primary),
              fontFamily: note.fontFamily,
              fontSize: note.fontSizePx,
            }}
          />
          <TextButton
            title="Move"
            tone="accent"
            disabled={pickedDay < today}
            onClick={() => void clear(task, { kind: 'day', day: pickedDay })}
          />
        </div>
      )}
      <TextButton title="Skip for now" tone="quiet" help="Leave this one as it is" onClick={() => goPast(task.id)} />
    </div>
  );
}

function reason(err: unknown): string {
  return err instanceof Error ? err.message : 'Try again.';
}
