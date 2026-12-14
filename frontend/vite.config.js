import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";
// the API the dev server proxies to; API_URL points it at an app on another port
const api = process.env.API_URL || "http://localhost:8080";
export default defineConfig({
  // GitHub Pages serves the public desk under /<repo>/
  base: process.env.PAGES_BASE || "/",
  plugins: [
    react(),
    // The public URL only serves the recorded runs. Link previews read this
    // HTML before React sets the document title.
    process.env.VITE_STATIC === "1" && {
      name: "surveillance-page-metadata",
      transformIndexHtml(html) {
        return html
          .replace(
            /<title>.*?<\/title>/,
            "<title>CrossBook — Market surveillance results</title>",
          )
          .replace(
            /<meta\s+name="description"[^>]*>/,
            '<meta name="description" content="Replay recorded experiments on CrossBook’s simulated stock exchange. Compare trading volume and detection rates with and without fake orders." />',
          );
      },
    },
  ],
  server: {
    proxy: {
      "/api": api,
      "/ws": { target: api.replace(/^http/, "ws"), ws: true },
    },
  },
});
