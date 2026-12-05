// Builds the plugin's desktop part (../gui.tsx) into dist/gui-experimental.cjs,
// which the Nix package installs at the plugin directory's root, where
// OpenCode's desktop app looks for it. The app provides Solid and OpenCode's
// modules, so the bundle holds only the plugin's own files.
import { gui } from "@opencode/plugin/gui/vite";
import { defineConfig } from "vite";

export default defineConfig({
  plugins: [gui({ entry: "../gui.tsx", outFile: "dist/gui-experimental.cjs" })],
  build: { minify: false },
});
