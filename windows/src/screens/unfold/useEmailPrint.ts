// Prints an email, or saves it as a PDF, from the clean light copy made for paper.
import { useCallback } from 'react';
import { useApp } from '../../state/AppContext';
import type { InboxRow } from '../../types/models';
import { getShownQuotedMessageIds } from '../mail/EmailHtmlFrame';
import { is24HourClock } from '../mail/mailHelpers';
import { buildPrintableEmailHtml, printEmailDocument, saveEmailAsPdfDocument } from '../mail/printEmail';

export function useEmailPrint(): {
  readonly print: (row: InboxRow) => void;
  readonly savePdf: (row: InboxRow) => Promise<void>;
} {
  const { openThreadDetail, plainTextByThread, preferences, remoteImagesLoadedByThread, pushToast } = useApp();

  const page = useCallback(
    (row: InboxRow): string => {
      const plainText = plainTextByThread[row.id] ?? preferences.plainTextFirst;
      return buildPrintableEmailHtml(row, openThreadDetail?.row.id === row.id ? openThreadDetail.messagesHtml : {}, {
        plainText,
        showQuotedByMsgId: getShownQuotedMessageIds(),
        allowWebPictures: !plainText && (preferences.remoteImages === 'load' || Boolean(remoteImagesLoadedByThread[row.id])),
        is24Hour: is24HourClock(preferences),
      });
    },
    [openThreadDetail, plainTextByThread, preferences, remoteImagesLoadedByThread]
  );

  const print = useCallback((row: InboxRow) => void printEmailDocument(page(row), row.thread.subject), [page]);
  const savePdf = useCallback(
    async (row: InboxRow) => {
      const res = await saveEmailAsPdfDocument(page(row), row.thread.subject);
      if (!res.ok && !res.cancelled && res.error) pushToast({ text: res.error, tone: 'note' });
    },
    [page, pushToast]
  );
  return { print, savePdf };
}
