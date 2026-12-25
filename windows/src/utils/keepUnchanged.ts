// Keeps the objects already on screen when a refresh brings the same things back as new ones, so a sync with nothing new in it draws nothing again.
import { useLayoutEffect, useRef } from 'react';

/** The same fields with the same values, one level down. */
export function sameValues(a: object, b: object): boolean {
  if (a === b) return true;
  const keys = Object.keys(a);
  if (keys.length !== Object.keys(b).length) return false;
  return keys.every((key) =>
    Object.is((a as Record<string, unknown>)[key], (b as Record<string, unknown>)[key])
  );
}

/** `next`, with each item that says what it said in `previous` left as the object it was. The same list when none changed. */
export function keepUnchanged<Item extends { readonly id: string }>(
  previous: readonly Item[],
  next: readonly Item[]
): readonly Item[] {
  if (previous === next) return previous;
  const before = new Map(previous.map((item) => [item.id, item]));
  let changed = previous.length !== next.length;
  const kept = next.map((item, index) => {
    const old = before.get(item.id);
    const same = old !== undefined && sameValues(old, item);
    if (!same || previous[index] !== old) changed = true;
    return same ? old : item;
  });
  return changed ? kept : previous;
}

/** `keepUnchanged` against what was last drawn. */
export function useUnchanged<Item extends { readonly id: string }>(
  items: readonly Item[]
): readonly Item[] {
  const drawn = useRef<readonly Item[]>(items);
  const kept = keepUnchanged(drawn.current, items);
  useLayoutEffect(() => {
    drawn.current = kept;
  });
  return kept;
}
