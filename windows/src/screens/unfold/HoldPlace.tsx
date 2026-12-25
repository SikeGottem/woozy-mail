// The mail list's scrolling: keeps the line that was clicked where it is on screen while another closes above it, moves only as far as the opened email needs to fit, and brings a draft into view.
import React from 'react';

export interface HoldPlaceProps {
  readonly openKey: string | null;
  readonly drafting: boolean;
  readonly reduceMotion: boolean;
  readonly children: React.ReactNode;
  readonly onFocusCapture?: (event: React.FocusEvent<HTMLDivElement>) => void;
}

interface Place {
  readonly key: string;
  readonly top: number;
}

const HEADER = 88;

export class HoldPlace extends React.Component<HoldPlaceProps> {
  private readonly scroller = React.createRef<HTMLDivElement>();
  private observer: ResizeObserver | null = null;
  private held: Place | null = null;

  /** The scrolling element, for arrow keys and Page Down. */
  get element(): HTMLDivElement | null {
    return this.scroller.current;
  }

  private band(key: string): HTMLElement | null {
    return (
      Array.from(this.scroller.current?.querySelectorAll<HTMLElement>('[data-unfold-band]') ?? []).find(
        (el) => el.dataset.unfoldBand === key
      ) ?? null
    );
  }

  private topOf(band: HTMLElement): number {
    return band.getBoundingClientRect().top - (this.scroller.current?.getBoundingClientRect().top ?? 0);
  }

  componentDidMount(): void {
    const { openKey } = this.props;
    const band = openKey ? this.band(openKey) : null;
    const scroller = this.scroller.current;
    if (band && scroller) scroller.scrollTop += this.topOf(band);
    for (const kind of ['wheel', 'pointerdown', 'keydown'] as const) {
      scroller?.addEventListener(kind, this.letGo, { passive: true });
    }
  }

  componentWillUnmount(): void {
    this.letGo();
    for (const kind of ['wheel', 'pointerdown', 'keydown'] as const) {
      this.scroller.current?.removeEventListener(kind, this.letGo);
    }
  }

  getSnapshotBeforeUpdate(prev: HoldPlaceProps): Place | null {
    const draftClosed = prev.drafting && !this.props.drafting && prev.openKey === this.props.openKey;
    if (prev.openKey === this.props.openKey && !draftClosed) return null;
    const key = this.props.openKey ?? prev.openKey;
    const band = key ? this.band(key) : null;
    return key && band ? { key, top: this.topOf(band) } : null;
  }

  componentDidUpdate(prev: HoldPlaceProps, _state: unknown, was: Place | null): void {
    const { openKey, drafting } = this.props;
    const scroller = this.scroller.current;
    if (!scroller) return;
    if (prev.openKey !== openKey || (prev.drafting && !drafting)) {
      this.letGo();
      const key = openKey ?? prev.openKey;
      const band = key ? this.band(key) : null;
      if (key && band) {
        const top = was ? Math.min(Math.max(was.top, 0), Math.max(scroller.clientHeight - HEADER, 0)) : 0;
        scroller.scrollTop += this.topOf(band) - top;
        if (openKey) this.hold({ key, top }, band);
      }
    }
    if (drafting && !prev.drafting) {
      this.letGo();
      window.setTimeout(() => {
        const draft = this.scroller.current?.querySelector<HTMLElement>('[data-unfold-draft]');
        draft?.scrollIntoView?.({ block: 'nearest', behavior: this.props.reduceMotion ? 'auto' : 'smooth' });
      }, 60);
    }
  }

  /** The email arrives in pieces: it is fitted again as it grows, until something is done to the list. */
  private hold(place: Place, band: HTMLElement): void {
    this.held = place;
    this.fit();
    if (typeof ResizeObserver === 'undefined') return;
    this.observer = new ResizeObserver(this.fit);
    this.observer.observe(band);
    if (this.scroller.current) this.observer.observe(this.scroller.current);
  }

  private readonly fit = (): void => {
    const scroller = this.scroller.current;
    const band = this.held ? this.band(this.held.key) : null;
    if (!scroller || !band || !this.held) return;
    const y = Math.min(this.held.top, Math.max(scroller.clientHeight - band.offsetHeight, 0));
    const by = this.topOf(band) - y;
    if (Math.abs(by) < 1) return;
    if (this.props.reduceMotion || typeof scroller.scrollBy !== 'function') scroller.scrollTop += by;
    else scroller.scrollBy({ top: by, behavior: 'smooth' });
  };

  private readonly letGo = (): void => {
    this.held = null;
    this.observer?.disconnect();
    this.observer = null;
  };

  render(): React.ReactNode {
    return (
      <div ref={this.scroller} className="unfold-scroller" data-testid="mail-list" onFocusCapture={this.props.onFocusCapture}>
        {this.props.children}
      </div>
    );
  }
}
