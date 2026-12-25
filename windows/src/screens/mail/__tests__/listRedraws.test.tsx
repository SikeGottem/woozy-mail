// Counts how many rows of a long made-up inbox are drawn again when the cursor moves down it.
import { act, cleanup, render, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';

const drawn: string[] = [];

// A row works out who it is from once each time it is drawn, so counting those calls counts the drawing.
vi.mock('../mailHelpers', async (original) => {
  const real = await original<typeof import('../mailHelpers')>();
  return {
    ...real,
    rowSenderDisplay: (...params: Parameters<typeof real.rowSenderDisplay>) => {
      drawn.push(params[0].id);
      return real.rowSenderDisplay(...params);
    },
  };
});

const { InboxPane } = await import('../InboxPane');

beforeEach(() => void (drawn.length = 0));
afterEach(cleanup);

describe('the inbox draws only the rows that changed', () => {
  it('draws the row the cursor left and the row it reached', async () => {
    const client = new BridgeClient({ preferredMode: 'demo', demoScenario: 'crowded' });
    await client.connect();
    let app: ReturnType<typeof useApp> | null = null;
    const Reader = (): null => {
      app = useApp();
      return null;
    };
    const { getAllByTestId } = render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <Reader />
          <InboxPane />
        </AppProvider>
      </ThemeProvider>
    );
    await waitFor(() => expect(app!.isBootstrapping).toBe(false));
    const rows = getAllByTestId(/^inbox-row-/).map((el) => el.dataset.testid!.slice('inbox-row-'.length));
    expect(rows.length).toBeGreaterThan(50);

    act(() => app!.setSelectedMailKey(rows[0]));
    drawn.length = 0;
    act(() => app!.setSelectedMailKey(rows[1]));
    expect(new Set(drawn)).toEqual(new Set([rows[0], rows[1]]));
    client.dispose();
  });
});
