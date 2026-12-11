// Renderer entrypoint for index.html: mounts the root Woozy Mail desktop App inside StrictMode.
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App';
import './theme/global.css';

const rootElement = document.getElementById('root');
if (!rootElement) {
  throw new Error('Could not find #root mount element in index.html.');
}

createRoot(rootElement).render(
  <StrictMode>
    <App />
  </StrictMode>
);
