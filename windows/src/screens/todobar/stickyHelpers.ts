// Sticky Journal pure line helpers (port of Sources/WoozyTodoCore/StickyNote.swift — T-6).

/**
 * Appends a note line verbatim (NO automatic "- " bullet prefix, matching macOS StickyLines.appending).
 */
export function appendingStickyLine(existing: string, rawLine: string): string {
  const clean = rawLine.trim();
  if (!clean) return existing;
  const trimmedExisting = existing.replace(/\s+$/, '');
  return trimmedExisting.length > 0 ? `${trimmedExisting}\n${clean}` : clean;
}

/**
 * Strips leading bullet or checkbox markers ("- ", "* ", "• ", "[ ] ", "[x] ") from a sticky line.
 */
export function strippingStickyMarker(line: string): string {
  return line
    .replace(/^\s*(?:[-*•]\s*)?(?:\[[ xX]\]\s*)?/, '')
    .trim();
}

/**
 * Heuristic matching macOS `StickyLines.looksLikeTask`: gates the "Make task" button so
 * markdown headings, dividers, pure URLs, completed `[x]` lines, and 1-char scraps aren't offered.
 */
export function looksLikeTask(rawLine: string): boolean {
  const trimmed = rawLine.trim();
  if (!trimmed) return false;
  // Already checked off
  if (/^(?:[-*•]\s*)?\[[xX]\]/.test(trimmed)) return false;
  // Markdown heading or horizontal divider
  if (/^#{1,6}\s/.test(trimmed) || /^[-_=*]{3,}$/.test(trimmed)) return false;
  // Pure URL or pure timestamp
  if (/^https?:\/\/\S+$/i.test(trimmed)) return false;
  if (/^\d{1,2}:\d{2}(?:\s*[ap]m)?$/i.test(trimmed)) return false;

  const stripped = strippingStickyMarker(trimmed);
  if (stripped.length < 3) return false;
  // Require at least one letter
  return /\p{L}/u.test(stripped);
}

/**
 * Removes a promoted line from a sticky note's content (preferring exact lineIndex if valid,
 * otherwise matching the first line whose stripped content equals `targetStripped`).
 */
export function removingStickyLine(
  content: string,
  target: { lineIndex?: number; strippedText?: string }
): string {
  const lines = content.split('\n');
  let removeIdx = -1;
  if (
    typeof target.lineIndex === 'number' &&
    target.lineIndex >= 0 &&
    target.lineIndex < lines.length
  ) {
    removeIdx = target.lineIndex;
  } else if (target.strippedText) {
    const wanted = target.strippedText.trim().toLowerCase();
    removeIdx = lines.findIndex(
      (l) => strippingStickyMarker(l).toLowerCase() === wanted
    );
  }
  if (removeIdx < 0) return content;
  const next = [...lines.slice(0, removeIdx), ...lines.slice(removeIdx + 1)];
  return next.join('\n').replace(/^\n+|\n+$/g, '');
}
