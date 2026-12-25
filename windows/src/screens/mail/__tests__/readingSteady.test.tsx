// An email shows once, whole: no words first and a layout on top of them, no empty card, and the next email opens at its own top.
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
  it('opens the next email at its top, not where the last one was scrolled to', async () => {
    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={createBridgeClient({ preferredMode: 'demo' })}>
          <MailScreen initialWidth={1320} />
        </AppProvider>
      </ThemeProvider>
    );
    fireEvent.click(await screen.findByText('Nadia Okafor'));
    const scroller = await screen.findByTestId('reading-scroll');
    scroller.scrollTop = 500;
    fireEvent.click(screen.getByText('Dr. Hannah Cho'));
    await waitFor(() => expect(screen.getByTestId('reading-scroll').scrollTop).toBe(0));
  });
});
