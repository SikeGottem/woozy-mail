// Counts how many lines of a long made-up inbox are drawn again when the cursor moves down it, and when an email opens.
import { act, cleanup, fireEvent, render, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';

const drawn: string[] = [];

// A line works out who it is from once each time it is drawn, so counting those calls counts the drawing.
vi.mock('../../mail/mailHelpers', async (original) => {
  const real = await original<typeof import('../../mail/mailHelpers')>();
  return {
    ...real,
    rowSenderDisplay: (...params: Parameters<typeof real.rowSenderDisplay>) => {
      drawn.push(params[0].id);
      return real.rowSenderDisplay(...params);
    },
  };
});

const { MailScreen } = await import('../../mail');

beforeEach(() => void (drawn.length = 0));
afterEach(cleanup);

describe('the inbox draws only the lines that changed', () => {
  it('draws the line the cursor left and the one it reached, and of an opening email only its own', async () => {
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
          <MailScreen initialWidth={1320} />
        </AppProvider>
      </ThemeProvider>
    );
    await waitFor(() => expect(app!.isBootstrapping).toBe(false));
    const rows = getAllByTestId(/^inbox-row-/).map((el) => el.dataset.testid!.slice('inbox-row-'.length));
    expect(rows.length).toBeGreaterThan(50);

    // The cursor shows once the keys are used.
    const down = (): void => void fireEvent.keyDown(document.body, { key: 'j', code: 'KeyJ' });
    act(() => app!.setSelectedMailKey(rows[0]));
    down();
    const [from, to] = [app!.selectedMailKey!, rows[rows.indexOf(app!.selectedMailKey!) + 1]];
    drawn.length = 0;
    down();
    expect(new Set(drawn)).toEqual(new Set([from, to]));

    drawn.length = 0;
    await act(async () => void (await app!.selectThread(to)));
    await waitFor(() => expect(app!.openThreadKey).toBe(to));
    expect(new Set(drawn)).toEqual(new Set([to]));
    client.dispose();
  }, 20_000);
});
