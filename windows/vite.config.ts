import path from 'node:path';
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  base: './',
  resolve: {
    alias: {
      '@': path.resolve(__dirname, 'src'),
    },
  },
  server: {
    host: '127.0.0.1',
    port: 5173,
    strictPort: true,
  },
  build: {
    outDir: 'dist',
    emptyOutDir: true,
    target: 'chrome130',
    sourcemap: false,
    rollupOptions: {
      input: {
        main: path.resolve(__dirname, 'index.html'),
        todobar: path.resolve(__dirname, 'todobar.html'),
      },
      output: {
        manualChunks(id) {
          if (id.includes('node_modules')) {
            if (id.includes('react') || id.includes('scheduler')) {
              return 'vendor-react';
            }
            if (id.includes('lucide-react')) {
              return 'vendor-icons';
            }
            return 'vendor';
          }
          if (id.includes('/src/bridge/demoFallback')) {
            return 'demo-fallback';
          }
          if (id.includes('/src/screens/tasks/')) {
            return 'screen-tasks';
          }
          // One chunk: these use each other, and chunks that import each other in a circle can leave the packaged app unable to start.
          if (/\/src\/screens\/(mail|calendar|unfold|settings)\//.test(id)) {
            return 'screens';
          }
          return undefined;
        },
      },
    },
  },
});
