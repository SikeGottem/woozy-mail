// Renderer entrypoint for index.html: mounts the root Woozy Mail desktop App inside StrictMode.
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App';
import { BridgeClient } from './bridge/client';
import './theme/global.css';

const rootElement = document.getElementById('root');
if (!rootElement) {
  throw new Error('Could not find #root mount element in index.html.');
}

// `npm run dev`, then `?demo=crowded`: a large made-up inbox and calendar, for judging how smoothly the app draws. Never in a build.
const client =
  import.meta.env.DEV && new URLSearchParams(window.location.search).get('demo') === 'crowded'
    ? new BridgeClient({ preferredMode: 'demo', demoScenario: 'crowded' })
    : undefined;

createRoot(rootElement).render(
  <StrictMode>
    <App client={client} />
  </StrictMode>
);
