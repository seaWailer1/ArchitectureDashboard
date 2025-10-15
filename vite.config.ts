import react from "@vitejs/plugin-react";
import path from "path";
import { defineConfig } from "vite";
// Removed Replit-specific plugins for portability. Add generic alternatives here if needed, e.g.
// import checker from 'vite-plugin-checker';
// import inspect from 'vite-plugin-inspect';

export default defineConfig({
  plugins: [
    react(),
    // add additional plugins here as needed for error overlays or build analysis
  ],
  resolve: {
    alias: {
      "@": path.resolve(import.meta.dirname, "client", "src"),
      "@shared": path.resolve(import.meta.dirname, "shared"),
      "@assets": path.resolve(import.meta.dirname, "attached_assets"),
    },
  },
  root: path.resolve(import.meta.dirname, "client"),
  build: {
    outDir: path.resolve(import.meta.dirname, "dist/public"),
    emptyOutDir: true,
  },
  server: {
    fs: {
      strict: true,
      deny: ["**/.*"],
    },
  },
});
