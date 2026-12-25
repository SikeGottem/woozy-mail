// A refresh that brings the same things back leaves the list and its items as the objects already drawn.
import { describe, expect, it } from 'vitest';
import { keepUnchanged, keepUnchangedByKey, sameAllDown } from '../keepUnchanged';

const list = (): Array<{ id: string; title: string }> => [
  { id: 'a', title: 'One' },
  { id: 'b', title: 'Two' },
];

describe('keepUnchanged', () => {
  it('gives back the same list when nothing changed', () => {
    const before = list();
    expect(keepUnchanged(before, list())).toBe(before);
  });

  it('swaps only the item that changed', () => {
    const before = list();
    const after = keepUnchanged(before, [{ id: 'a', title: 'One' }, { id: 'b', title: 'New' }]);
    expect(after).not.toBe(before);
    expect(after[0]).toBe(before[0]);
    expect(after[1]).toEqual({ id: 'b', title: 'New' });
  });

  it('notices an item added, taken away or moved', () => {
    const before = list();
    expect(keepUnchanged(before, [...list(), { id: 'c', title: 'Three' }])).toHaveLength(3);
    expect(keepUnchanged(before, list().slice(0, 1))).toEqual([before[0]]);
    expect(keepUnchanged(before, list().reverse())).toEqual([before[1], before[0]]);
  });

  it('notices a field added', () => {
    const before: Array<{ id: string; title?: string }> = [{ id: 'a' }];
    expect(keepUnchanged(before, [{ id: 'a', title: undefined }])).not.toBe(before);
  });
});

describe('keepUnchangedByKey', () => {
  it('keeps each entry that says the same, and the record when all do', () => {
    const before = { a: { html: 'one' }, b: { html: 'two' } };
    expect(keepUnchangedByKey(before, { a: { html: 'one' }, b: { html: 'two' } })).toBe(before);
    const after = keepUnchangedByKey(before, { a: { html: 'one' }, b: { html: 'new' } });
    expect(after.a).toBe(before.a);
    expect(after.b).toEqual({ html: 'new' });
    expect(keepUnchangedByKey(before, {})).toEqual({});
  });
});

describe('sameAllDown', () => {
  it('compares what is inside, not which object it is', () => {
    const row = (read: boolean): object => ({ id: 'a', thread: { read, messages: [{ id: 'm', to: [] }] }, brief: null });
    expect(sameAllDown(row(true), row(true))).toBe(true);
    expect(sameAllDown(row(true), row(false))).toBe(false);
    expect(sameAllDown({ a: undefined }, { b: undefined })).toBe(false);
    expect(sameAllDown([], {})).toBe(false);
    expect(sameAllDown(null, {})).toBe(false);
  });
});
