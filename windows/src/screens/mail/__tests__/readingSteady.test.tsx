// An email shows once, whole: no words first and a layout on top of them, no empty card, and the next email opens where its line was clicked.
import React from 'react';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { createBridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';
import type { MailMessage, SanitizedMessageHtml } from '../../../types/models';
import { EmailHtmlFrame } from '../EmailHtmlFrame';
import { MailScreen } from '../index';

const message = (hasHtml: boolean): MailMessage => ({
  id: 'm1',
  threadId: 't1',
  from: { name: 'Ada', email: 'ada@example.com', displayName: 'Ada' },
  to: [],
  cc: [],
  replyTo: [],
  subject: 'Proof',
  date: '2026-11-26T03:00:00.000Z',
  bodyText: 'The words of it',
  quotedText: null,
  snippet: '',
  isFromMe: false,
  isAutomated: false,
  hasHtml,
  attachments: [],
  listUnsubscribe: null,
  listUnsubscribePost: null,
});

const html: SanitizedMessageHtml = {
  isDesigned: true,
  hasWebPictures: false,
  hidesQuotes: false,
  sanitizedHtml: '<table><tr><td>Laid out</td></tr></table>',
};

function frame(hasHtml: boolean, messageHtml: SanitizedMessageHtml | null, plain = false): React.ReactElement {
  return (
    <ThemeProvider initialThemeId="classic" persist={false}>
      <EmailHtmlFrame
        threadKey="t1"
        message={message(hasHtml)}
        messageHtml={messageHtml}
        plainTextMode={plain}
        onTogglePlainText={() => {}}
        remoteImagesLoaded={false}
        onLoadRemoteImages={() => {}}
      />
    </ThemeProvider>
  );
}

const opacity = (id: string): string => screen.getByTestId(id).style.opacity;

afterEach(() => {
  vi.useRealTimers();
  vi.restoreAllMocks();
  cleanup();
});

describe('an email shows once, whole', () => {
  it('shows a plain email at once', () => {
    render(frame(false, null));
    expect(opacity('email-words-m1')).toBe('1');
  });

  it('holds the words back while a layout is on its way, but not for long', () => {
    vi.useFakeTimers();
    render(frame(true, null));
    expect(opacity('email-words-m1')).toBe('0');
    act(() => void vi.advanceTimersByTime(250));
    expect(opacity('email-words-m1')).toBe('1');
  });

  it('shows the words at once when plain text was asked for', () => {
    render(frame(true, null, true));
    expect(opacity('email-words-m1')).toBe('1');
  });

  it('draws the card once its page is in, or after a moment if it is slow', () => {
    vi.useFakeTimers();
    render(frame(true, html));
    expect(opacity('email-card-m1')).toBe('0');
    act(() => void vi.advanceTimersByTime(450));
    expect(opacity('email-card-m1')).toBe('1');
    cleanup();
    render(frame(true, html));
    fireEvent.load(screen.getByTitle('Email message from Ada'));
    expect(opacity('email-card-m1')).toBe('1');
  });
});

describe('stepping through mail', () => {
  it('opens the next email on the line that was clicked, however tall the one closing above it was', async () => {
    // jsdom lays nothing out: every line is 40 high, and an open email 900.
    const height = (el: Element): number => (el.querySelector('[data-testid^="email-words-"], [data-testid^="email-card-"]') ? 900 : 40);
    vi.spyOn(Element.prototype, 'getBoundingClientRect').mockImplementation(function (this: Element) {
      const band = this.closest('[data-unfold-band]');
      const list = this.closest('[data-testid="mail-list"]');
      let top = 0;
      if (band && list) {
        for (const each of Array.from(list.querySelectorAll('[data-unfold-band]'))) {
          if (each === band) break;
          top += height(each);
        }
        top -= list.scrollTop;
      }
      return new DOMRect(0, top, 800, band ? height(band) : 600);
    });
    vi.spyOn(Element.prototype, 'clientHeight', 'get').mockReturnValue(600);
    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={createBridgeClient({ preferredMode: 'demo' })}>
          <MailScreen initialWidth={1320} />
        </AppProvider>
      </ThemeProvider>
    );
    fireEvent.click(await screen.findByText('Nadia Okafor'));
    const list = screen.getByTestId('mail-list');
    await waitFor(() => expect(list.querySelector('[data-testid^="email-words-"], [data-testid^="email-card-"]')).toBeTruthy());
    // Read to the end of it, so the next line is on screen.
    list.scrollTop = 700;
    const next = screen.getByText('Dr. Hannah Cho').closest<HTMLElement>('[data-unfold-band]')!;
    const key = next.dataset.unfoldBand;
    const clickedAt = next.getBoundingClientRect().top;
    fireEvent.click(screen.getByText('Dr. Hannah Cho'));
    const opened = (): HTMLElement => Array.from(list.querySelectorAll<HTMLElement>('[data-unfold-band]')).find((el) => el.dataset.unfoldBand === key)!;
    await waitFor(() => expect(height(opened())).toBe(900));
    expect(clickedAt).toBeGreaterThan(0);
    expect(opened().getBoundingClientRect().top).toBe(clickedAt);
  });
});
