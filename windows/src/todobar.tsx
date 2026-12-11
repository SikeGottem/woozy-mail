// Renderer entrypoint for todobar.html: mounts ThemeProvider, AppProvider, and TodoBarApp for the floating To-Do Bar window.
import { Component, StrictMode, type ErrorInfo, type ReactNode } from 'react';
import { createRoot } from 'react-dom/client';
import { TodoBarApp } from './screens/todobar';
import { AppProvider } from './state';
import { ThemeProvider } from './theme';
import './theme/global.css';

interface TodoBarErrorBoundaryState {
  readonly hasError: boolean;
  readonly message: string;
}

class TodoBarErrorBoundary extends Component<
  { readonly children: ReactNode },
  TodoBarErrorBoundaryState
> {
  public constructor(props: { readonly children: ReactNode }) {
    super(props);
    this.state = { hasError: false, message: '' };
  }

  public static getDerivedStateFromError(error: unknown): TodoBarErrorBoundaryState {
    const raw = error instanceof Error ? error.message : String(error ?? '');
    return {
      hasError: true,
      message: raw.trim().slice(0, 180) || 'Display error in To-Do Bar.',
    };
  }

  public componentDidCatch(error: Error, info: ErrorInfo): void {
    if (typeof console !== 'undefined' && typeof console.error === 'function') {
      console.error(
        `[WoozyTodoBar ErrorBoundary] ${error.name}: ${error.message}`,
        info.componentStack
      );
    }
  }

  public render(): ReactNode {
    if (!this.state.hasError) {
      return this.props.children;
    }
    return (
      <div
        role="alert"
        style={{
          padding: 16,
          borderRadius: 16,
          backgroundColor: 'var(--ink-paper, #FFFFFF)',
          color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
          border: '1px solid var(--ink-rule, rgba(0, 0, 0, 0.12))',
          fontFamily:
            'var(--font-family, "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif)',
          fontSize: 13,
          display: 'flex',
          flexDirection: 'column',
          gap: 8,
        }}
      >
        <strong>To-Do Bar couldn&apos;t render</strong>
        <span style={{ color: 'var(--ink-secondary, rgba(0, 0, 0, 0.72))' }}>
          {this.state.message}
        </span>
        <button
          type="button"
          onClick={() => this.setState({ hasError: false, message: '' })}
          style={{
            alignSelf: 'flex-start',
            padding: '6px 12px',
            borderRadius: 8,
            border: 'none',
            backgroundColor: 'var(--ink-accent, #0058D0)',
            color: 'var(--ink-on-accent, #FFFFFF)',
            cursor: 'pointer',
          }}
        >
          Try again
        </button>
      </div>
    );
  }
}

const rootElement = document.getElementById('root');
if (!rootElement) {
  throw new Error('Could not find #root mount element in todobar.html.');
}

createRoot(rootElement).render(
  <StrictMode>
    <TodoBarErrorBoundary>
      <ThemeProvider persist injectRoot>
        <AppProvider scope="todobar">
          <TodoBarApp withProviders={false} />
        </AppProvider>
      </ThemeProvider>
    </TodoBarErrorBoundary>
  </StrictMode>
);
