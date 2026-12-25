// The 'crowded' demo scenario is the ordinary demo with a large inbox and a busy calendar on top, all on example.com addresses.
import { describe, expect, it } from 'vitest';
import { crowdEvents, crowdThread, CROWD_THREADS } from '../demoCrowd';
import { DemoBridgeAdapter } from '../demoFallback';

describe('the crowded demo', () => {
  it('adds its mail and events to the ordinary demo', () => {
    const now = new Date(2026, 10, 26, 14, 10);
    const count = (adapter: DemoBridgeAdapter): { mail: number; events: number } => {
      const { inboxThreads, events } = adapter as unknown as { inboxThreads: unknown[]; events: unknown[] };
      return { mail: inboxThreads.length, events: events.length };
    };
    const plain = count(new DemoBridgeAdapter(now));
    const crowded = count(new DemoBridgeAdapter(now, { scenario: 'crowded' }));
    expect(crowded.mail - plain.mail).toBe(CROWD_THREADS);
    expect(crowded.events - plain.events).toBe(crowdEvents().length);
  });

  it('uses only example.com', () => {
    for (let index = 0; index < CROWD_THREADS; index += 1) {
      expect(crowdThread(index).email).toMatch(/@example\.com$/);
    }
  });
});
