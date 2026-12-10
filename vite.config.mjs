import { defineConfig } from 'vite';

export default defineConfig({
  build: {
    rolldownOptions: {
      input: ['index.html', 'privacy/index.html', 'support/index.html'],
    },
  },
});
