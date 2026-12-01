import React, { createContext, lazy, Suspense, useContext, useEffect, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import StaffSidebar from './StaffSidebar';
import AppHeader from './AppHeader';
import { CommandPaletteProvider } from '../CommandPalette/useCommandPalette';

// CMD-149: with the flag on, the chrome (sidebar, strip) is Astryx; the content frame below is unchanged. All Astryx code is in this lazy
// module, so a flag-off build never contains it.
// The env test is written inline (not via lib/featureFlags) so the bundler can drop the whole branch and its chunk when the flag is off.
const NewShellChrome = import.meta.env.VITE_ENABLE_NEW_SHELL === 'true' ? lazy(() => import('../../new-shell/NewShellChrome')) : null;

// The scroller of the content frame (desktop). Pages that need to scroll programmatically use this instead of `window`.
const ScrollerContext = createContext(null);
export const useAppScroller = () => useContext(ScrollerContext);

// One shell for every signed-in dashboard page: sidebar + 48px header + a rounded, bordered content frame.
//
// lg+: the shell is h-dvh and the frame is clipped, so its border and rounded corner stay put like a window frame while
//      only the inner `.content-scroll` scroller moves (variant "page"). Variant "fill" (the calendar) has no scroller of its
//      own: the child fills the frame and manages its own scroll.
// <lg: plain document scroll, as before, so the browser chrome can collapse and the floating bottom nav behaves the same.
//
// Props: sidebar (StaffSidebar props), header (AppHeader props), banner (between header and frame), floating (toasts etc.),
//        aside (e.g. the Assistant panel, stays fixed beside the frame), asideOpen (adds the gap while it is open).
const AppShell = ({ sidebar, header, banner = null, floating = null, aside = null, asideOpen = false, variant = 'page', children }) => {
  const [collapsed, setCollapsed] = useState(false);
  const scrollerRef = useRef(null);
  const { pathname, search } = useLocation();
  const view = new URLSearchParams(search).get('view');

  // New page or dashboard view -> start at the top (the window scrolls on mobile, the frame's scroller on desktop).
  useEffect(() => {
    if (scrollerRef.current) scrollerRef.current.scrollTop = 0;
    window.scrollTo(0, 0);
  }, [pathname, view]);

  const fill = variant === 'fill';

  // CMD-226: the new shell's page is the boards' #f1f1f1 with white cards and the 1px --line between sidebar and page (kit.py:117) (flag-off frame below keeps surface-dim + border).
  const frame = (
    <div className={`relative z-0 flex ${asideOpen ? 'gap-2 sm:gap-3' : ''} ${fill ? 'flex-1 min-h-0' : 'flex-1 min-h-0'}`}>
      <div className="app-shell-frame flex-1 min-w-0 min-h-0 overflow-clip border-l border-[var(--color-border)] bg-[var(--color-background-body)]">
        <ScrollerContext.Provider value={scrollerRef}>
          <div
            ref={scrollerRef}
            className={fill ? 'h-full overflow-hidden' : 'content-scroll h-full overflow-y-auto px-3 sm:px-4 md:px-6 lg:px-8 py-3 sm:py-4'}
          >
            {children}
          </div>
        </ScrollerContext.Provider>
      </div>
      {aside}
    </div>
  );

  if (NewShellChrome) {
    return (
      <CommandPaletteProvider assistantEnabled={!!aside}>
        <Suspense fallback={null}>
          <NewShellChrome header={header} banner={banner} floating={floating}>{frame}</NewShellChrome>
        </Suspense>
      </CommandPaletteProvider>
    );
  }

  return (
    <CommandPaletteProvider assistantEnabled={!!aside}>
    <div className={`app-shell min-h-screen bg-surface-sidebar lg:h-dvh lg:overflow-hidden ${fill ? 'h-dvh overflow-hidden' : ''}`}>
      <StaffSidebar {...sidebar} onCollapseChange={setCollapsed} />

      <div className={`app-shell-main ${collapsed ? 'lg:ml-16' : 'lg:ml-60'} transition-all duration-200 flex flex-col pb-24 lg:pb-0 lg:h-dvh ${fill ? 'h-dvh' : ''}`}>
        <AppHeader {...header} />
        {banner}
        {floating}

        <div className={`relative z-0 flex ${asideOpen ? 'gap-2 sm:gap-3' : ''} ${fill ? 'flex-1 min-h-0' : 'flex-1 min-h-[calc(100dvh-48px)] lg:min-h-0'}`}>
          <main className="app-shell-frame flex-1 min-w-0 min-h-0 overflow-clip rounded-tl-2xl border-l border-t border-border bg-surface-dim">
            <ScrollerContext.Provider value={scrollerRef}>
              <div
                ref={scrollerRef}
                className={fill
                  ? 'h-full overflow-hidden'
                  : 'content-scroll h-full lg:overflow-y-auto px-3 sm:px-4 md:px-6 lg:px-8 py-3 sm:py-4'}
              >
                {children}
              </div>
            </ScrollerContext.Provider>
          </main>
          {aside}
        </div>
      </div>
    </div>
    </CommandPaletteProvider>
  );
};

export default AppShell;
