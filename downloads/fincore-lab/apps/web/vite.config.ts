import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';

// base './' permite publicar a mesma build em qualquer subpasta
// (ex.: carlloscabrall.github.io/fincore-lab/) sem recompilar.
export default defineConfig({
  plugins: [react()],
  base: './',
});
