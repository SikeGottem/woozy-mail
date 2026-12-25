// State behind "Anything left?": looks through every mailbox when the list is opened or refreshed, sorts it again as mail changes, and lets go of what needs nothing more. Reads only.
import { useCallback, useEffect, useRef, useState } from 'react';
import type { BridgeClient } from '../bridge/client';
import type { LooseEndsResponse } from '../types/models';

/** A look younger than this is kept when the list is opened again. */
const FRESH_FOR_MS = 120_000;

export interface LooseEndsState {
  readonly looseEnds: LooseEndsResponse | null;
  /** Every mailbox is being read now. */
  readonly looseEndsLooking: boolean;
  /** Why the last look never came back, or null. */
  readonly looseEndsFailure: string | null;
  /** Reads every mailbox. Without `force`, a look that is still fresh and whole is kept. */
  readonly lookForLeft: (force?: boolean) => Promise<void>;
  /** Keeps, or takes back, "nothing more is needed", and shows it at once. Throws when it could not be kept. */
  readonly keepLetGo: (key: string, on: boolean) => Promise<void>;
}

/**
 * @param accountsKey the accounts on show: adding or removing one means looking again.
 * @param mail anything that changes when mail does: the list is sorted again after each change while it is on show.
 */
export function useLooseEnds(
  client: BridgeClient,
  active: boolean,
  accountsKey: string,
  mail: readonly unknown[]
): LooseEndsState {
  const [looseEnds, setLooseEnds] = useState<LooseEndsResponse | null>(null);
  const [looseEndsLooking, setLooking] = useState(false);
  const [looseEndsFailure, setFailure] = useState<string | null>(null);
  const latest = useRef<LooseEndsResponse | null>(null);
  /** The last look failed, or the accounts changed since: the next one is not skipped. */
  const stale = useRef(false);
  const accountsKnown = useRef(accountsKey);
  const lookSeq = useRef(0);
  const sortSeq = useRef(0);
  const looking = useRef(false);

  const show = useCallback((next: LooseEndsResponse) => {
    latest.current = next;
    setLooseEnds(next);
  }, []);

  /** Sorts what is already known again. An answer overtaken by a newer one is dropped. */
  const sortAgain = useCallback(async () => {
    const seq = ++sortSeq.current;
    try {
      const next = await client.mail.looseEnds(false);
      if (seq === sortSeq.current) show(next);
    } catch {
      // The list on show stays; a look that fails says so itself.
    }
  }, [client, show]);

  const lookForLeft = useCallback(
    async (force = false) => {
      if (looking.current && !force) return;
      const known = latest.current;
      if (
        !force &&
        !stale.current &&
        known?.lookedAt &&
        known.checked.length > 0 &&
        Object.keys(known.problems).length === 0 &&
        Date.now() - Date.parse(known.lookedAt) < FRESH_FOR_MS
      ) {
        return;
      }
      const seq = ++lookSeq.current;
      looking.current = true;
      setLooking(true);
      try {
        const next = await client.mail.looseEnds(true);
        if (seq !== lookSeq.current) return;
        sortSeq.current += 1;
        stale.current = false;
        setFailure(null);
        show(next);
      } catch (err) {
        if (seq !== lookSeq.current) return;
        stale.current = true;
        setFailure(err instanceof Error ? err.message : 'The mailboxes did not answer.');
      } finally {
        if (seq === lookSeq.current) {
          looking.current = false;
          setLooking(false);
        }
      }
    },
    [client, show]
  );

  const keepLetGo = useCallback(
    async (key: string, on: boolean) => {
      await client.mail.setLetGo(key, on);
      await sortAgain();
    },
    [client, sortAgain]
  );

  useEffect(() => {
    const changed = accountsKnown.current !== accountsKey && accountsKnown.current !== '';
    accountsKnown.current = accountsKey;
    if (changed) stale.current = true;
    if (active && accountsKey !== '') void lookForLeft(changed);
  }, [active, accountsKey, lookForLeft]);

  useEffect(() => {
    if (active) void sortAgain();
  }, [active, sortAgain, ...mail]);

  return { looseEnds, looseEndsLooking, looseEndsFailure, lookForLeft, keepLetGo };
}
