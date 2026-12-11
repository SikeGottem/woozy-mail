// Smart Capture extended parser (#project, !priority) & Levenshtein near-duplicate detection (port of SmartCapture.swift & TextMatching.swift — T-9).
import type { Project, TaskPriority } from '../../types/models';
import { parseTaskQuickAdd, type ParsedTaskQuickAdd } from '../../utils/dateParser';

export function normalizeTaskTitle(title: string): string {
  return title
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s]/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

/** Standard Levenshtein edit distance (port of TextMatching.swift). */
export function editDistance(a: string, b: string): number {
  if (a === b) return 0;
  if (a.length === 0) return b.length;
  if (b.length === 0) return a.length;

  let prev = new Array<number>(b.length + 1);
  let curr = new Array<number>(b.length + 1);
  for (let j = 0; j <= b.length; j += 1) prev[j] = j;

  for (let i = 1; i <= a.length; i += 1) {
    curr[0] = i;
    const ca = a.charCodeAt(i - 1);
    for (let j = 1; j <= b.length; j += 1) {
      const cost = ca === b.charCodeAt(j - 1) ? 0 : 1;
      curr[j] = Math.min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost);
    }
    const tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}

/**
 * Returns true if two task titles are exact or Levenshtein near-duplicates (T-9).
 */
export function titlesAreNearDuplicates(a: string, b: string): boolean {
  const na = normalizeTaskTitle(a);
  const nb = normalizeTaskTitle(b);
  if (!na || !nb) return false;
  if (na === nb) return true;
  const maxLen = Math.max(na.length, nb.length);
  if (maxLen < 5) return false;
  const dist = editDistance(na, nb);
  const maxAllowed = Math.min(2, Math.floor(maxLen * 0.22));
  return dist <= Math.max(1, maxAllowed);
}

export interface ExtendedCaptureChip {
  readonly kind: 'date' | 'time' | 'repeat' | 'duration' | 'allDay' | 'project' | 'priority';
  readonly label: string;
}

export interface ExtendedSmartCapture extends Omit<ParsedTaskQuickAdd, 'chips'> {
  readonly projectId: number | null;
  readonly projectName: string | null;
  readonly priority: TaskPriority | null;
  readonly chips: ExtendedCaptureChip[];
}

const PRIORITY_TOKEN_MAP: Record<string, { priority: TaskPriority; label: string }> = {
  critical: { priority: 'critical', label: 'Critical' },
  urgent: { priority: 'critical', label: 'Urgent' },
  p1: { priority: 'critical', label: 'Critical' },
  high: { priority: 'high', label: 'High' },
  p2: { priority: 'high', label: 'High' },
  med: { priority: 'medium', label: 'Medium' },
  medium: { priority: 'medium', label: 'Medium' },
  p3: { priority: 'medium', label: 'Medium' },
  low: { priority: 'low', label: 'Low' },
  p4: { priority: 'low', label: 'Low' },
};

/**
 * Parses `#project` and `!priority` tokens in addition to `parseTaskQuickAdd` date/time/repeat/duration tokens (T-9).
 */
export function parseSmartCaptureExtended(
  raw: string,
  projects: readonly Project[],
  now: Date = new Date(),
  is24Hour = false
): ExtendedSmartCapture {
  let working = raw;
  let projectId: number | null = null;
  let projectName: string | null = null;
  let priority: TaskPriority | null = null;
  let priorityLabel: string | null = null;

  // Extract !priority token
  working = working.replace(
    /(^|\s)!(critical|urgent|high|medium|med|low|p1|p2|p3|p4)\b/gi,
    (match, lead: string, token: string) => {
      const info = PRIORITY_TOKEN_MAP[token.toLowerCase()];
      if (!info || priority !== null) return match;
      priority = info.priority;
      priorityLabel = info.label;
      return lead;
    }
  );

  // Extract #project token matching an active/known project by slug or prefix
  const activeProjects = projects.filter((p) => p.status !== 'archived');
  working = working.replace(
    /(^|\s)#([a-zA-Z0-9_-]+)/g,
    (match, lead: string, rawTag: string) => {
      if (projectId !== null) return match;
      const needle = rawTag.toLowerCase().replace(/[-_]/g, '');
      const exact = activeProjects.find(
        (p) => p.name.toLowerCase().replace(/[^a-z0-9]/g, '') === needle
      );
      const prefix =
        exact ??
        activeProjects.find((p) =>
          p.name.toLowerCase().replace(/[^a-z0-9]/g, '').startsWith(needle)
        );
      if (!prefix) return match;
      projectId = prefix.id;
      projectName = prefix.name;
      return lead;
    }
  );

  const base = parseTaskQuickAdd(working.replace(/\s+/g, ' ').trim(), now, is24Hour);
  const chips: ExtendedCaptureChip[] = base.chips.map((c) => ({
    kind: c.kind,
    label: c.label,
  }));

  if (projectName) {
    chips.push({ kind: 'project', label: `#${projectName}` });
  }
  if (priorityLabel) {
    chips.push({ kind: 'priority', label: priorityLabel });
  }

  return {
    ...base,
    projectId,
    projectName,
    priority,
    chips,
  };
}
