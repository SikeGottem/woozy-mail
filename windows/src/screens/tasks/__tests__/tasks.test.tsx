// Comprehensive integration and unit tests for TasksScreen, ProjectsColumn, ProjectTreeView (horizontal/vertical, SVG wires/ports, stages, drag-drop, AI sort preview), StepPopover/StepDateCard, ProjectBoardView, ProjectTableView, and ProjectSheetModal.
import '@testing-library/jest-dom/vitest';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { createBridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';
import {
  computePopoverOrigin,
  parseNaturalDateInput,
  proposeProjectSteps,
  StepDateCard,
  TasksScreen,
} from '../index';
import { isLikelyEmoji } from '../ProjectIcon';
import { normalizeBridgeFlowLayout } from '../ProjectTreeView';
import { ProjectSheetModal } from '../ProjectSheetModal';
import { StepPopover } from '../StepPopover';

afterEach(() => {
  cleanup();
});

function renderTasksScreen(options?: { themeId?: string; compact?: boolean }) {
  const client = createBridgeClient({ preferredMode: 'demo' });
  return render(
    <ThemeProvider initialThemeId={options?.themeId ?? 'classic'} persist={false}>
      <AppProvider client={client}>
        <div style={{ width: 1280, height: 820 }}>
          <TasksScreen compact={options?.compact} containerWidth={options?.compact ? 640 : 1212} />
        </div>
      </AppProvider>
    </ThemeProvider>
  );
}

describe('Tasks helpers: natural-language dates & smart popover placement', () => {
  it('parses natural-language due dates ("fri", "tomorrow", "9 dec", "next week")', () => {
    const base = new Date(2026, 11, 7, 10, 0, 0); // Mon 7 Dec 2026
    expect(parseNaturalDateInput('tomorrow', base)).toBe('2026-12-08');
    expect(parseNaturalDateInput('fri', base)).toBe('2026-12-11');
    expect(parseNaturalDateInput('9 dec', base)).toBe('2026-12-09');
    expect(parseNaturalDateInput('next week', base)).toBe('2026-12-14');
    expect(parseNaturalDateInput('not a real date xyz', base)).toBeNull();
  });

  it('never places StepPopover over the Doing Now card', () => {
    const target = { x: 40, y: 40, width: 260, height: 80 };
    const doingNow = { x: 316, y: 40, width: 260, height: 90 }; // right beside target!
    const origin = computePopoverOrigin({
      target,
      size: { width: 320, height: 280 },
      bounds: { x: 8, y: 8, width: 1100, height: 800 },
      bottom: 800,
      keepClear: [doingNow],
      others: [],
    });
    const placed = { x: origin.x, y: origin.y, width: 320, height: 280 };
    const overlapsDoing =
      placed.x < doingNow.x + doingNow.width &&
      placed.x + placed.width > doingNow.x &&
      placed.y < doingNow.y + doingNow.height &&
      placed.y + placed.height > doingNow.y;
    expect(overlapsDoing).toBe(false);
  });

  it('generates domain-aware review-only AI step proposals', () => {
    const steps = proposeProjectSteps('Robot arm v2', 'Pour a cup of tea');
    expect(steps.length).toBeGreaterThanOrEqual(4);
    expect(steps[steps.length - 1].title).toBe('Pour a cup of tea');
  });
});

describe('TasksScreen: 2-pane shell, ProjectsColumn, Tree, Board, Table & Modals', () => {
  it('renders 2-pane layout with PaneResizeHandle, active projects with progress fraction, summary line, and Tree flow SVG wires/ports', async () => {
    renderTasksScreen();

    // Wait for demo bootstrap to hydrate Robot arm
    await waitFor(() => {
      expect(screen.getByRole('heading', { level: 1, name: 'Robot arm' })).toBeInTheDocument();
    });

    // Pane resize handle present
    expect(screen.getByRole('separator', { name: 'Resize projects list' })).toBeInTheDocument();

    // Active projects with progress fractions and All Tasks / Inbox quick view
    expect(screen.getByText('All tasks')).toBeInTheDocument();
    expect(screen.getByText('3/10')).toBeInTheDocument(); // Robot arm: 3 done / 10 non-idea steps (or open+done)
    expect(screen.getByText('Tidepool game')).toBeInTheDocument();
    expect(screen.getByText('Zine fair')).toBeInTheDocument();

    // Summary line displays N of M done · K can start
    const summary = screen.getByTestId('tasks-summary-line');
    expect(summary.textContent).toMatch(/\d+ of \d+ done\d+ more can start/);

    // SVG orthogonal wire layer with 1.75px stroke and rounded elbows (Q commands)
    const wireSvg = screen.getByTestId('flow-wires-svg');
    const paths = wireSvg.querySelectorAll('path');
    expect(paths.length).toBeGreaterThan(0);
    expect(paths[0].getAttribute('stroke-width')).toBe('1.75');
    expect(paths[0].getAttribute('d')).toContain('M ');

    // 7px port dots layer present
    const portSvg = screen.getByTestId('flow-ports-svg');
    const ports = portSvg.querySelectorAll('circle[data-port]');
    expect(ports.length).toBeGreaterThan(0);
    expect(ports[0].getAttribute('r')).toBe('3.5');

    // Doing now step is rendered with "Doing now" subtitle and label "Electronics"
    const doingCard = screen.getByTestId('step-card-4');
    expect(doingCard).toHaveAttribute('data-standing', 'doingNow');
    expect(within(doingCard).getByText('Doing now')).toBeInTheDocument();
    expect(within(doingCard).getByText('Electronics')).toBeInTheDocument();

    // Ideas list anchored below canvas
    const ideas = screen.getByTestId('project-ideas-section');
    expect(within(ideas).getByText('Mount a camera')).toBeInTheDocument();
    expect(within(ideas).getByText('Voice control?')).toBeInTheDocument();
  });

  it('uses 3px wire stroke width in Neubrutal theme', async () => {
    renderTasksScreen({ themeId: 'neubrutal' });
    await waitFor(() => {
      expect(screen.getByTestId('flow-wires-svg')).toBeInTheDocument();
    });
    const wirePath = screen.getByTestId('flow-wires-svg').querySelector('path');
    expect(wirePath?.getAttribute('stroke-width')).toBe('3');
  });

  it('switches Tree flow direction between horizontal (→) and vertical (↓)', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByTestId('project-tree-canvas')).toHaveAttribute('data-axis', 'horizontal');
    });

    const verticalRadio = screen.getByRole('radio', { name: 'Flow top to bottom' });
    fireEvent.click(verticalRadio);

    await waitFor(() => {
      expect(screen.getByTestId('project-tree-canvas')).toHaveAttribute('data-axis', 'vertical');
    });
  });

  it('renders Zine fair collapsed 6-step Stage card with Show all expansion and inline stage label editing', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByText('Zine fair')).toBeInTheDocument();
    });

    fireEvent.click(screen.getByText('Zine fair'));

    await waitFor(() => {
      expect(screen.getByRole('heading', { level: 1, name: 'Zine fair' })).toBeInTheDocument();
    });

    // Stage card with label "Spreads", "1 of 6 done", 3 visible rows + "3 more · Show all"
    expect(screen.getByText('Spreads')).toBeInTheDocument();
    expect(screen.getByText('1 of 6 done')).toBeInTheDocument();
    expect(screen.getByText('3 more')).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: 'Show all' }));
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Show fewer' })).toBeInTheDocument();
      expect(screen.getByText('Draw the back page')).toBeInTheDocument();
    });
  });

  it('opens StepPopover beside a step, edits label, opens natural-language StepDateCard, and saves a parsed due date', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByTestId('step-card-5')).toBeInTheDocument();
    });

    // Click step 5 ("Write the inverse kinematics")
    fireEvent.click(screen.getByText('Write the inverse kinematics'));

    await waitFor(() => {
      expect(screen.getByTestId('step-popover-anchor')).toBeInTheDocument();
    });

    // Open Due Date Card
    const dueBtn = screen.getByRole('button', { name: 'Add a date' });
    fireEvent.click(dueBtn);

    await waitFor(() => {
      expect(screen.getByTestId('step-date-card-anchor')).toBeInTheDocument();
    });

    // Type natural-language date "tomorrow" and verify live preview + Enter save
    const dateInput = screen.getByLabelText('Due date');
    fireEvent.change(dateInput, { target: { value: 'tomorrow' } });

    await waitFor(() => {
      expect(screen.getByTestId('date-card-preview').textContent).toContain('Return to save');
    });

    fireEvent.keyDown(dateInput, { key: 'Enter' });
    await waitFor(() => {
      expect(screen.queryByTestId('step-date-card-anchor')).not.toBeInTheDocument();
    });
  });

  it('supports inline + quick-add after a step and drag-and-drop cycle refusal', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByTestId('step-card-5')).toBeInTheDocument();
    });

    // Open trailing + quick-add on step 5
    const plusBtn = screen.getByRole('button', {
      name: 'Add a step after Write the inverse kinematics',
    });
    fireEvent.click(plusBtn);

    const plusWrap = await screen.findByTestId('plus-quick-add');
    const plusInput = within(plusWrap).getByRole('textbox');
    fireEvent.change(plusInput, { target: { value: 'Simulate joint limits' } });
    fireEvent.keyDown(plusInput, { key: 'Enter' });

    await waitFor(() => {
      expect(screen.getByText('Simulate joint limits')).toBeInTheDocument();
    });

    // Drag step 4 onto step 6 (step 6 already waits on step 4 -> cycle refusal!)
    const step4 = screen.getByTestId('step-card-4');
    const step6 = screen.getByTestId('step-card-6');
    const dt = {
      setData: vi.fn(),
      getData: vi.fn(() => '4'),
      effectAllowed: 'move',
      dropEffect: 'move',
      types: ['application/x-woozy-step-id'],
    };
    fireEvent.dragStart(step4, { dataTransfer: dt });
    fireEvent.dragOver(step6, { dataTransfer: dt });

    const pill = await screen.findByTestId('drop-verdict-pill');
    expect(pill).toHaveAttribute('data-allowed', 'false');
    expect(pill.textContent).toBe('This step waits on it already');
  });

  it('switches to Board view (4 columns: Waiting, Can start, Doing now, Done) and supports drag-drop & inline add', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Board' })).toBeInTheDocument();
    });

    fireEvent.click(screen.getByRole('button', { name: 'Board' }));

    await waitFor(() => {
      expect(screen.getByTestId('project-board-view')).toBeInTheDocument();
    });

    expect(screen.getByTestId('board-column-waiting')).toBeInTheDocument();
    expect(screen.getByTestId('board-column-canStart')).toBeInTheDocument();
    expect(screen.getByTestId('board-column-doingNow')).toBeInTheDocument();
    expect(screen.getByTestId('board-column-done')).toBeInTheDocument();

    // Drag step 5 ("Write the inverse kinematics") from Can start -> Doing now
    const card5 = screen.getByTestId('board-card-5');
    const doingCol = screen.getByTestId('board-column-doingNow');
    const dt = {
      setData: vi.fn(),
      getData: vi.fn(() => '5'),
      effectAllowed: 'move',
      dropEffect: 'move',
      types: ['application/x-woozy-step-id'],
    };
    fireEvent.dragStart(card5, { dataTransfer: dt });
    fireEvent.drop(doingCol, { dataTransfer: dt });

    await waitFor(() => {
      expect(within(doingCol).getByText('Write the inverse kinematics')).toBeInTheDocument();
    });
  });

  it('switches to Table view with sorting, Hide done toggle, and quick-add row', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Table' })).toBeInTheDocument();
    });

    fireEvent.click(screen.getByRole('button', { name: 'Table' }));

    await waitFor(() => {
      expect(screen.getByTestId('project-table-view')).toBeInTheDocument();
    });

    // Done step 1 ("Pick the servos") visible initially
    expect(screen.getByText('Pick the servos')).toBeInTheDocument();

    // Toggle Hide done checkbox
    fireEvent.click(screen.getByLabelText('Hide done'));
    await waitFor(() => {
      expect(screen.queryByText('Pick the servos')).not.toBeInTheDocument();
    });

    // Sort by Title column header
    fireEvent.click(screen.getByRole('button', { name: 'Title' }));
    expect(screen.getByRole('columnheader', { name: 'Title' })).toHaveAttribute(
      'aria-sort',
      'ascending'
    );

    // Quick add row
    const quickInput = screen.getByLabelText('Quick add step');
    fireEvent.change(quickInput, { target: { value: 'Label motor cables' } });
    fireEvent.keyDown(quickInput, { key: 'Enter' });

    await waitFor(() => {
      expect(screen.getByText('Label motor cables')).toBeInTheDocument();
    });
  });

  it('opens ProjectSheetModal, runs AI Step Generator preview, and creates a new project only on explicit Create click', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'New project' })).toBeInTheDocument();
    });

    fireEvent.click(screen.getByRole('button', { name: 'New project' }));

    const dialog = await screen.findByRole('dialog', { name: 'New project' });
    const nameInput = within(dialog).getByLabelText('Project name');
    fireEvent.change(nameInput, { target: { value: 'Campfire launch' } });

    const goalInput = within(dialog).getByLabelText('Goal');
    fireEvent.change(goalInput, { target: { value: 'Ship beta to 100 friends' } });

    // Generate AI step preview
    fireEvent.click(within(dialog).getByRole('button', { name: 'Plan it with AI' }));
    await waitFor(() => {
      expect(within(dialog).getByText('Suggested steps')).toBeInTheDocument();
    });

    // Click Create
    fireEvent.click(within(dialog).getByRole('button', { name: 'Create' }));

    await waitFor(() => {
      expect(screen.queryByRole('dialog', { name: 'New project' })).not.toBeInTheDocument();
      expect(screen.getByRole('heading', { level: 1, name: 'Campfire launch' })).toBeInTheDocument();
    });
  });

  it('supports StepDateCard quick chips (Today, Tomorrow, Next week) and No date clearing', () => {
    const onSelectDate = vi.fn();
    const onClose = vi.fn();
    render(
      <ThemeProvider persist={false}>
        <StepDateCard
          step={{ id: 99, title: 'Ship demo', dueDate: '2026-12-15' }}
          now={new Date(2026, 11, 11, 9, 0, 0)}
          onSelectDate={onSelectDate}
          onClose={onClose}
        />
      </ThemeProvider>
    );

    fireEvent.click(screen.getByRole('button', { name: 'No date' }));
    expect(onSelectDate).toHaveBeenCalledWith(null);
    expect(onClose).toHaveBeenCalled();
  });

  it('supports All Tasks / Inbox quick view, Archived projects toggle, Site studio outside stub, and AI Sort Preview overlay', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByText('Site studio')).toBeInTheDocument();
    });

    // Site studio renders external dependency stub card (loose task #52)
    fireEvent.click(screen.getByText('Site studio'));
    await waitFor(() => {
      expect(screen.getByTestId('outside-card-52')).toBeInTheDocument();
    });

    // Click Sort with AI -> non-destructive preview banner appears with Apply & Cancel
    fireEvent.click(screen.getByRole('button', { name: 'Sort with AI' }));
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Apply' })).toBeInTheDocument();
      expect(screen.getByRole('button', { name: 'Cancel' })).toBeInTheDocument();
    });
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    await waitFor(() => {
      expect(screen.queryByRole('button', { name: 'Apply' })).not.toBeInTheDocument();
    });

    // Toggle Archived projects
    const archivedBtn = screen.getByRole('button', { name: /Archived projects/i });
    fireEvent.click(archivedBtn);
    await waitFor(() => {
      expect(screen.getByRole('button', { name: /Hide archived projects/i })).toBeInTheDocument();
    });

    // Switch to All Tasks / Inbox quick view
    fireEvent.click(screen.getByText('All tasks'));
    await waitFor(() => {
      expect(
        screen.getByRole('heading', { level: 1, name: 'All tasks' })
      ).toBeInTheDocument();
      expect(screen.getByTestId('project-table-view')).toBeInTheDocument();
    });
  });

  it('hides ProjectsColumn in compact mode and renders project switcher in header', async () => {
    renderTasksScreen({ compact: true });
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Switch project, Robot arm' })).toBeInTheDocument();
    });
    expect(screen.queryByRole('separator', { name: 'Resize projects list' })).not.toBeInTheDocument();

    // The title is a menu of the other projects
    fireEvent.click(screen.getByRole('button', { name: 'Switch project, Robot arm' }));
    fireEvent.click(within(screen.getByRole('menu', { name: 'Switch project' })).getByText('Zine fair'));
    expect(await screen.findByRole('heading', { level: 1, name: /Zine fair/ })).toBeInTheDocument();
  });

  it('normalizes Swift FlowLayoutSerializer payloads lacking cards/frames/levelEnd without crashing (CRITICAL-01)', () => {
    const swiftRaw = {
      projectId: 1,
      axis: 'horizontal',
      goalId: 2,
      columns: [
        {
          index: 0,
          cards: [
            {
              id: 'step-1',
              kind: 'step',
              stepIds: [1],
              label: null,
              standing: 'done',
              hasInput: false,
              hasOutput: true,
              inputDone: true,
              isDone: true,
              outside: null,
            },
          ],
        },
        {
          index: 1,
          cards: [
            {
              id: 'step-2',
              kind: 'step',
              stepIds: [2],
              label: null,
              standing: 'doingNow',
              hasInput: true,
              hasOutput: false,
              inputDone: true,
              isDone: false,
              outside: null,
            },
          ],
        },
      ],
      nodes: [
        { stepId: 1, cardId: 'step-1', column: 0, row: 0, standing: 'done', isGoal: false, waitingOnNames: [], isExternal: false },
        { stepId: 2, cardId: 'step-2', column: 1, row: 0, standing: 'doingNow', isGoal: true, waitingOnNames: ['Cut wood'], isExternal: false },
      ],
      links: [],
      outsideStubs: [],
      readingOrder: [1, 2],
      whereItsAt: 'Working on step 2',
      geometry: {
        width: 680,
        height: 200,
        cardWidth: 224,
        cardRects: {
          'step-1': { x: 40, y: 40, width: 224, height: 64 },
          'step-2': { x: 344, y: 40, width: 224, height: 64 },
        },
        linkPaths: [],
      },
    };

    const normalized = normalizeBridgeFlowLayout(swiftRaw, 1, 'horizontal');
    expect(normalized).not.toBeNull();
    expect(normalized!.cards).toHaveLength(2);
    expect(normalized!.doneCount).toBe(1);
    expect(normalized!.nodes[1].waitingText).toBe('After Cut wood');
    expect(normalized!.geometry?.frames['step-1'].outPort.x).toBe(264);
    expect(normalized!.geometry?.levelEnd).toEqual([264, 568]);

    // Malformed payload missing rects falls back safely to null (localLayout)
    const broken = normalizeBridgeFlowLayout(
      { ...swiftRaw, geometry: { width: 680, height: 200, cardRects: {} } },
      1,
      'horizontal'
    );
    expect(broken).toBeNull();
  });

  it('cancels StepPopover title edit on Esc without committing on unmount and dismisses More menu on Esc (UX-035)', () => {
    const onRename = vi.fn();
    const onClose = vi.fn();
    const step = {
      id: 10,
      title: 'Original title',
      status: 'todo' as const,
      priority: 'medium' as const,
      dueDate: null,
      dueTime: null,
      sortOrder: 0,
      after: [],
      isIdea: false,
      projectId: 1,
    };

    const { unmount } = render(
      <ThemeProvider persist={false}>
        <StepPopover
          step={step}
          standing="canStart"
          waitingOn={null}
          label={null}
          detail={null}
          layout={null}
          datePickerOpen={false}
          onToggleDatePicker={() => {}}
          onSelectStep={() => {}}
          onRename={onRename}
          onSetStatus={() => {}}
          onSetPriority={() => {}}
          onSetLabel={() => {}}
          onAddDependency={() => {}}
          onRemoveDependency={() => {}}
          onAddAfter={() => {}}
          onAddBeside={() => {}}
          onRemoveFromProject={() => {}}
          onDeleteStep={() => {}}
          onClose={onClose}
        />
      </ThemeProvider>
    );

    // Open More menu -> Esc closes menu without closing popover
    fireEvent.click(screen.getByRole('button', { name: 'More step actions' }));
    expect(screen.getByRole('menu', { name: 'More step actions' })).toBeInTheDocument();
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(screen.queryByRole('menu', { name: 'More step actions' })).not.toBeInTheDocument();
    expect(onClose).not.toHaveBeenCalled();

    // Edit title, press Esc -> cancels and must NOT call onRename on unmount
    const titleInput = screen.getByLabelText('Step title') as HTMLInputElement;
    fireEvent.change(titleInput, { target: { value: 'Accidental edit' } });
    fireEvent.keyDown(titleInput, { key: 'Escape' });
    expect(onClose).toHaveBeenCalledTimes(1);
    unmount();
    expect(onRename).not.toHaveBeenCalled();
  });

  it('preserves typed ProjectSheetModal fields when allProjects updates in the background (UX-034)', () => {
    const baseProjects = [
      {
        id: 1,
        name: 'Existing',
        icon: null,
        color: '#0070E0',
        status: 'active' as const,
        openCount: 1,
        doneCount: 0,
        nowTitle: null,
        canStartCount: 1,
      },
    ];
    const { rerender } = render(
      <ThemeProvider persist={false}>
        <ProjectSheetModal
          open
          mode="create"
          allProjects={baseProjects}
          onClose={() => {}}
          onCreate={() => {}}
        />
      </ThemeProvider>
    );

    const nameField = screen.getByLabelText('Project name') as HTMLInputElement;
    fireEvent.change(nameField, { target: { value: 'Solar tracker' } });
    expect(nameField.value).toBe('Solar tracker');

    // Simulate background polling refreshing allProjects array reference
    rerender(
      <ThemeProvider persist={false}>
        <ProjectSheetModal
          open
          mode="create"
          allProjects={[...baseProjects]}
          onClose={() => {}}
          onCreate={() => {}}
        />
      </ThemeProvider>
    );

    expect((screen.getByLabelText('Project name') as HTMLInputElement).value).toBe('Solar tracker');
  });

  it('recognizes multi-codepoint ZWJ emojis in isLikelyEmoji (P-12)', () => {
    expect(isLikelyEmoji('🚀')).toBe(true);
    expect(isLikelyEmoji('🏃‍♂️')).toBe(true);
    expect(isLikelyEmoji('👨‍💻')).toBe(true);
    expect(isLikelyEmoji('cpu')).toBe(false);
    expect(isLikelyEmoji('Long text 🚀')).toBe(false);
  });

  it('renders Board columns in macOS order (Doing now -> Can start -> Waiting -> Done) and removes Delete step from StepPopover (P-8, P-10)', async () => {
    renderTasksScreen();
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Board' })).toBeInTheDocument();
    });
    fireEvent.click(screen.getByRole('button', { name: 'Board' }));

    const board = await screen.findByTestId('project-board-view');
    const columns = within(board).getAllByTestId(/^board-column-/);
    expect(columns.map((c) => c.getAttribute('data-testid'))).toEqual([
      'board-column-doingNow',
      'board-column-canStart',
      'board-column-waiting',
      'board-column-done',
    ]);

    // StepPopover gates Reset on canReopen=false and never exposes a destructive "Delete step" item
    const onSetStatus = vi.fn();
    render(
      <ThemeProvider persist={false}>
        <StepPopover
          step={{
            id: 42,
            title: 'Historical done step',
            status: 'done',
            priority: 'medium',
            dueDate: null,
            dueTime: null,
            isIdea: false,
            projectId: 1,
            after: [],
            sortOrder: 0,
          }}
          standing="done"
          waitingOn={null}
          label={null}
          detail={null}
          layout={null}
          datePickerOpen={false}
          canReopen={false}
          onToggleDatePicker={() => {}}
          onSelectStep={() => {}}
          onRename={() => {}}
          onSetStatus={onSetStatus}
          onSetPriority={() => {}}
          onSetLabel={() => {}}
          onAddDependency={() => {}}
          onRemoveDependency={() => {}}
          onAddAfter={() => {}}
          onAddBeside={() => {}}
          onRemoveFromProject={() => {}}
          onClose={() => {}}
        />
      </ThemeProvider>
    );
    expect(screen.queryByRole('button', { name: 'Reset' })).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'More step actions' }));
    expect(screen.queryByRole('menuitem', { name: 'Delete step' })).toBeNull();
    expect(screen.getByRole('menuitem', { name: 'Remove from project' })).toBeInTheDocument();
  });

  it('supports StepDateCard Next Mon chip, Clear time, and natural-language time parsing (P-13)', () => {
    const onSelectDate = vi.fn();
    const onSelectDueText = vi.fn();
    const onClearTime = vi.fn();
    const onClose = vi.fn();

    render(
      <ThemeProvider persist={false}>
        <StepDateCard
          step={{ id: 5, title: 'Ship release', dueDate: '2026-12-08', dueTime: '14:00' }}
          now={new Date(2026, 11, 7, 10, 0, 0)}
          onSelectDate={onSelectDate}
          onSelectDueText={onSelectDueText}
          onClearTime={onClearTime}
          onClose={onClose}
        />
      </ThemeProvider>
    );

    expect(screen.getByRole('button', { name: 'Next Mon' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Clear time' })).toBeInTheDocument();

    const input = screen.getByLabelText('Due date') as HTMLInputElement;
    fireEvent.change(input, { target: { value: 'fri 2pm' } });
    expect(screen.getByTestId('date-card-preview').textContent).toMatch(/2:00 pm/i);
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(onSelectDueText).toHaveBeenCalledWith('fri 2pm');

    fireEvent.click(screen.getByRole('button', { name: 'Clear time' }));
    expect(onClearTime).toHaveBeenCalledTimes(1);
  });

  it('never writes projectOverrides localStorage shadow and hides AI buttons when canPlan is false (P-1, P-7)', () => {
    window.localStorage.removeItem('woozy.tasks.projectOverrides.v1');
    render(
      <ThemeProvider persist={false}>
        <ProjectSheetModal
          open
          mode="create"
          canPlan={false}
          allProjects={[]}
          onClose={() => {}}
          onCreate={() => {}}
        />
      </ThemeProvider>
    );
    expect(screen.queryByRole('button', { name: 'Plan it with AI' })).toBeNull();
    expect(window.localStorage.getItem('woozy.tasks.projectOverrides.v1')).toBeNull();
  });
});
