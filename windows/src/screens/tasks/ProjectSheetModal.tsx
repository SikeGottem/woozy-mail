// Create / Edit Project modal: name, 24-icon picker, 8-colour palette, description/goal, status chips, and review-only AI Step Generator preview.
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Sparkles, X } from 'lucide-react';
import {
  Chip,
  Dot,
  IconButton,
  LineField,
  MailButton,
  SectionHeader,
  TextButton,
} from '../../components/ui';
import {
  boxEdge,
  boxEdgeWidth,
  rgbaToCss,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import type { Project, ProjectStatus } from '../../types/models';
import { stepAfterText, stepShortTitle } from '../../utils/flowLayout';
import { ProjectIconTile, renderProjectGlyph } from './ProjectIcon';
import {
  firstUnusedPaletteIndex,
  normalizeProjectSymbol,
  paletteColorRgba,
  PROJECT_GLYPHS,
  PROJECT_PALETTE_HEXES,
  PROJECT_PALETTE_NAMES,
  PROJECT_STATUS_WORDS,
  projectPaletteIndex,
  proposeProjectSteps,
  suggestProjectIcon,
  type ProposedNewStep,
} from './tasksHelpers';

export interface ProjectSheetModalProps {
  readonly open: boolean;
  readonly mode: 'create' | 'edit';
  readonly project?: Project | null;
  readonly initialGoal?: string;
  readonly allProjects: readonly Project[];
  /** P-7: Gate AI step planning button when Bridge reports AI unavailable. */
  readonly canPlan?: boolean;
  /** P-7: Optional async Bridge `projects.planNew` call (falls back to local heuristic when absent). */
  readonly onRequestAiPlan?: (name: string, goal: string) => Promise<ProposedNewStep[]>;
  readonly onClose: () => void;
  readonly onCreate: (payload: {
    name: string;
    icon: string | null;
    color: string;
    goal: string;
    steps: string[];
    stepPlan?: ReadonlyArray<{ id: string; title: string; afterIds: readonly string[] }>;
  }) => Promise<void> | void;
  readonly onUpdate?: (payload: {
    projectId: number;
    name: string;
    icon: string | null;
    color: string;
    goal: string;
    status: ProjectStatus;
  }) => Promise<void> | void;
  readonly onDissolve?: (projectId: number) => void;
}

export function ProjectSheetModal({
  open,
  mode,
  project,
  initialGoal = '',
  allProjects,
  canPlan = true,
  onRequestAiPlan,
  onClose,
  onCreate,
  onUpdate,
  onDissolve,
}: ProjectSheetModalProps): React.ReactElement | null {
  const ink = useInk();
  const isNew = mode === 'create' || !project;

  const [name, setName] = useState('');
  const [goal, setGoal] = useState('');
  const [icon, setIcon] = useState<string | null>(null);
  const [iconPicked, setIconPicked] = useState(false);
  const [colorIndex, setColorIndex] = useState(0);
  const [status, setStatus] = useState<ProjectStatus>('active');
  const [proposedSteps, setProposedSteps] = useState<ProposedNewStep[]>([]);
  const [aiBusy, setAiBusy] = useState(false);
  const [saving, setSaving] = useState(false);

  const allProjectsRef = useRef(allProjects);
  allProjectsRef.current = allProjects;
  const projectRef = useRef(project);
  projectRef.current = project;
  const previousFocusRef = useRef<HTMLElement | null>(null);

  // Restore focus cleanly when modal closes.
  useEffect(() => {
    if (open) {
      previousFocusRef.current =
        document.activeElement instanceof HTMLElement ? document.activeElement : null;
    } else if (previousFocusRef.current) {
      const target = previousFocusRef.current;
      previousFocusRef.current = null;
      if (target.isConnected) {
        target.focus();
      }
    }
  }, [open]);

  // Reset form ONLY when modal opens or switches between create/edit target — never on background polling of allProjects (UX-034).
  const targetProjectId = project?.id ?? null;
  useEffect(() => {
    if (!open) return;
    if (isNew) {
      setName('');
      setGoal(initialGoal);
      setIcon(null);
      setIconPicked(false);
      setColorIndex(firstUnusedPaletteIndex(allProjectsRef.current));
      setStatus('active');
      setProposedSteps([]);
    } else if (projectRef.current) {
      const p = projectRef.current;
      setName(p.name);
      setGoal(initialGoal);
      setIcon(normalizeProjectSymbol(p.icon));
      setIconPicked(Boolean(p.icon));
      setColorIndex(projectPaletteIndex(p.color) ?? 0);
      setStatus(p.status);
      setProposedSteps([]);
    }
    setAiBusy(false);
    setSaving(false);
  }, [open, isNew, targetProjectId, initialGoal]);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      }
    };
    window.addEventListener('keydown', onKey, true);
    return () => window.removeEventListener('keydown', onKey, true);
  }, [open, onClose]);

  const trimmedName = name.trim();
  const effectiveIcon = isNew
    ? iconPicked
      ? icon
      : icon ?? suggestProjectIcon(name)
    : icon;
  const activeColorRgba = paletteColorRgba(ink, colorIndex);
  const activeHex = PROJECT_PALETTE_HEXES[colorIndex] ?? PROJECT_PALETTE_HEXES[0];

  const includedProposedSteps = useMemo(
    () => proposedSteps.filter((s) => s.included && s.title.trim().length > 0),
    [proposedSteps]
  );

  if (!open) return null;

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));

  const handlePlanSteps = async (): Promise<void> => {
    if (!trimmedName || !canPlan) return;
    setAiBusy(true);
    try {
      // Review-only plan proposal — zero automatic writes until user clicks Create (CONTRACT.md).
      const generated = onRequestAiPlan
        ? await onRequestAiPlan(trimmedName, goal)
        : proposeProjectSteps(trimmedName, goal);
      setProposedSteps(generated);
    } finally {
      setAiBusy(false);
    }
  };

  const handleSubmit = async (): Promise<void> => {
    if (!trimmedName || saving) return;
    setSaving(true);
    try {
      if (isNew) {
        const includedIds = new Set(includedProposedSteps.map((s) => s.id));
        const stepPlan = includedProposedSteps.map((s) => ({
          id: s.id,
          title: s.title.trim(),
          afterIds: s.afterIds.filter((depId) => includedIds.has(depId)),
        }));
        await onCreate({
          name: trimmedName,
          icon: effectiveIcon,
          color: activeHex,
          goal: goal.trim(),
          steps: stepPlan.map((s) => s.title),
          stepPlan,
        });
      } else if (project && onUpdate) {
        await onUpdate({
          projectId: project.id,
          name: trimmedName,
          icon: effectiveIcon,
          color: activeHex,
          goal: goal.trim(),
          status,
        });
      }
      onClose();
    } finally {
      setSaving(false);
    }
  };

  return (
    <div
      role="presentation"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) onClose();
      }}
      style={{
        position: 'fixed',
        inset: 0,
        backgroundColor: rgbaToCss(ink.veil),
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        zIndex: 100,
        padding: SPACE.l,
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label={isNew ? 'New project' : 'Edit project'}
        className="woozy-animate-modal"
        style={{
          width: 480,
          maxWidth: '100%',
          maxHeight: 640,
          overflowY: 'auto',
          borderRadius: ink.radius.modal,
          backgroundColor: rgbaToCss(ink.paper),
          border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: shadowsToCss(ink.modalShadows),
          padding: `${SPACE.xl}px ${EDGE.gutter}px`,
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.l,
        }}
      >
        {/* Header: live icon preview + project name */}
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m }}>
          <ProjectIconTile
            icon={effectiveIcon}
            name={trimmedName || 'P'}
            color={activeColorRgba}
            size="column"
          />
          <div style={{ flex: 1, minWidth: 0 }}>
            <LineField
              label="Project name"
              value={name}
              onChange={setName}
              placeholder="Project name"
              typeStyle="title"
              weight={600}
              autoFocus
              onKeyDown={(e) => {
                if (e.key === 'Enter' && trimmedName) {
                  e.preventDefault();
                  void handleSubmit();
                }
              }}
            />
          </div>
        </div>

        {/* Icon picker (24 curated icons) */}
        <FormFactRow label="Icon" alignTop>
          <div
            role="radiogroup"
            aria-label="Project icon"
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fill, 28px)',
              gap: SPACE.xs,
            }}
          >
            {PROJECT_GLYPHS.map((glyph) => {
              const on = effectiveIcon === glyph.symbol;
              return (
                <PickCell
                  key={glyph.symbol}
                  on={on}
                  label={glyph.label}
                  onClick={() => {
                    setIcon(glyph.symbol);
                    setIconPicked(true);
                  }}
                >
                  {renderProjectGlyph(
                    glyph.symbol,
                    ICON_SIZE.control,
                    rgbaToCss(on ? activeColorRgba : ink.secondary),
                    on ? 2.1 : 1.75
                  )}
                </PickCell>
              );
            })}
          </div>
        </FormFactRow>

        {/* Colour picker (8 calendar dot colours) */}
        <FormFactRow label="Colour">
          <div
            role="radiogroup"
            aria-label="Project colour"
            style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.xs }}
          >
            {PROJECT_PALETTE_HEXES.map((hex, idx) => (
              <PickCell
                key={hex}
                on={colorIndex === idx}
                label={PROJECT_PALETTE_NAMES[idx] ?? `Colour ${idx + 1}`}
                onClick={() => setColorIndex(idx)}
              >
                <Dot color={paletteColorRgba(ink, idx)} size={14} />
              </PickCell>
            ))}
          </div>
        </FormFactRow>

        {/* Description / Goal */}
        <FormFactRow label="Goal">
          <LineField
            label="Goal"
            value={goal}
            onChange={setGoal}
            placeholder="What is it for? One sentence"
            typeStyle="body"
            onKeyDown={(e) => {
              if (e.key === 'Enter' && isNew && trimmedName && canPlan) {
                e.preventDefault();
                void handlePlanSteps();
              }
            }}
          />
        </FormFactRow>

        {/* Project status (Edit mode) */}
        {!isNew && (
          <FormFactRow label="Status">
            <div style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.l }}>
              {(['active', 'on_hold', 'done', 'archived'] as const).map((st) => (
                <Chip
                  key={st}
                  kind="choice"
                  title={PROJECT_STATUS_WORDS[st]}
                  on={status === st}
                  onClick={() => setStatus(st)}
                />
              ))}
            </div>
          </FormFactRow>
        )}

        {/* AI Step Generator Preview (Create mode — P-7 gated on canPlan) */}
        {isNew && canPlan && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, flexWrap: 'wrap' }}>
              <TextButton
                title={aiBusy ? 'Planning…' : 'Plan it with AI'}
                tone="accent"
                icon={<Sparkles size={ICON_SIZE.inline} strokeWidth={2} />}
                busy={aiBusy}
                disabled={!trimmedName}
                help="Suggest steps to review. Nothing is created until Create"
                onClick={() => void handlePlanSteps()}
              />
              {proposedSteps.length === 0 && !aiBusy && (
                <span
                  style={{
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Suggested steps appear here to review first.
                </span>
              )}
            </div>

            {proposedSteps.length > 0 && (
              <div style={{ marginTop: SPACE.xs }}>
                <SectionHeader
                  title="Suggested steps"
                  count={includedProposedSteps.length}
                  style={{ paddingTop: 0 }}
                  trailing={
                    <TextButton
                      title="Clear"
                      tone="quiet"
                      help="Drop suggested steps"
                      onClick={() => setProposedSteps([])}
                    />
                  }
                />
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
                  {proposedSteps.map((step, idx) => {
                    const stepById = new Map(proposedSteps.map((s) => [s.id, s]));
                    const afterShorts = step.afterIds
                      .map((depId) => stepById.get(depId)?.title)
                      .filter((t): t is string => Boolean(t))
                      .map(stepShortTitle);
                    const afterLine =
                      afterShorts.length > 0 ? stepAfterText(afterShorts) : null;
                    return (
                      <div
                        key={step.id}
                        style={{
                          display: 'flex',
                          alignItems: 'flex-start',
                          gap: SPACE.s,
                        }}
                      >
                        <span
                          className="woozy-tabular-nums"
                          style={{
                            width: 20,
                            height: HEIGHT.compact,
                            display: 'inline-flex',
                            alignItems: 'center',
                            justifyContent: 'flex-end',
                            fontFamily: noteTypo.fontFamily,
                            fontSize: noteTypo.fontSizePx,
                            color: rgbaToCss(ink.secondary),
                            flexShrink: 0,
                          }}
                        >
                          {idx + 1}
                        </span>
                        <div style={{ flex: 1, minWidth: 0 }}>
                          <LineField
                            label={`Step ${idx + 1}`}
                            value={step.title}
                            onChange={(val) =>
                              setProposedSteps((prev) =>
                                prev.map((item) =>
                                  item.id === step.id ? { ...item, title: val } : item
                                )
                              )
                            }
                            placeholder="Step"
                            typeStyle="note"
                          />
                          {afterLine && (
                            <div
                              style={{
                                fontFamily: tinyTypo.fontFamily,
                                fontSize: tinyTypo.fontSizePx,
                                color: rgbaToCss(ink.secondary),
                                marginTop: SPACE.hair,
                              }}
                            >
                              {afterLine}
                            </div>
                          )}
                        </div>
                        <IconButton
                          icon={<X size={ICON_SIZE.inline} strokeWidth={2} />}
                          label={`Remove step ${idx + 1}`}
                          help="Leave this step out"
                          size="compact"
                          onClick={() =>
                            setProposedSteps((prev) =>
                              prev
                                .filter((item) => item.id !== step.id)
                                .map((item) => ({
                                  ...item,
                                  afterIds: item.afterIds.filter((depId) => depId !== step.id),
                                }))
                            )
                          }
                        />
                      </div>
                    );
                  })}
                </div>
                <div
                  style={{
                    marginTop: SPACE.s,
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Added with the project only when you click Create.
                </div>
              </div>
            )}
          </div>
        )}

        {/* Footer */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.l,
            paddingTop: SPACE.s,
          }}
        >
          {isNew ? (
            <>
              <MailButton
                title={saving ? 'Creating…' : 'Create'}
                busy={saving}
                disabled={!trimmedName}
                help="Create the project, Enter"
                onClick={() => void handleSubmit()}
              />
              <TextButton
                title="Cancel"
                tone="quiet"
                help="Close without creating, Esc"
                onClick={onClose}
              />
            </>
          ) : (
            <>
              <MailButton
                title="Done"
                disabled={!trimmedName}
                help="Save changes and close"
                onClick={() => void handleSubmit()}
              />
              <TextButton title="Cancel" tone="quiet" onClick={onClose} />
              <div style={{ flex: 1 }} />
              {project && onDissolve && (
                <TextButton
                  title="Not a project"
                  tone="destructive"
                  help="Moves open steps back to loose tasks and archives the project"
                  onClick={() => {
                    onDissolve(project.id);
                    onClose();
                  }}
                />
              )}
            </>
          )}
        </div>
      </div>
    </div>
  );
}

function FormFactRow({
  label,
  alignTop = false,
  children,
}: {
  readonly label: string;
  readonly alignTop?: boolean;
  readonly children: React.ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div
      style={{
        display: 'flex',
        alignItems: alignTop ? 'flex-start' : 'center',
        gap: SPACE.m,
      }}
    >
      <span
        style={{
          width: 64,
          flexShrink: 0,
          paddingTop: alignTop ? SPACE.xs : 0,
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          color: rgbaToCss(ink.secondary),
        }}
      >
        {label}
      </span>
      <div style={{ flex: 1, minWidth: 0 }}>{children}</div>
    </div>
  );
}

function PickCell({
  on,
  label,
  onClick,
  children,
}: {
  readonly on: boolean;
  readonly label: string;
  readonly onClick: () => void;
  readonly children: React.ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const [hover, setHover] = useState(false);

  return (
    <button
      type="button"
      role="radio"
      aria-checked={on}
      aria-label={label}
      title={label}
      onClick={onClick}
      onMouseEnter={() => setHover(true)}
      onMouseLeave={() => setHover(false)}
      className="woozy-focusable"
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        width: HEIGHT.compact,
        height: HEIGHT.compact,
        padding: 0,
        borderRadius: ink.radius.compact,
        backgroundColor: on
          ? rgbaToCss(ink.selection)
          : hover
            ? rgbaToCss(ink.hover)
            : 'transparent',
        border: on
          ? `${STROKE.focus}px solid ${rgbaToCss(ink.accent)}`
          : ink.increaseContrast
            ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
            : '1px solid transparent',
        cursor: 'pointer',
        transition: 'background-color 120ms ease-out',
      }}
    >
      {children}
    </button>
  );
}
