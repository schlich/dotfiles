// Explore jj-shape's terminal modes in a two-change repository.
import { always } from "@antithesishq/bombadil";
import {
  escapeReturnsTo,
  keys,
  modeAlwaysShown,
  rows,
  settles,
} from "./keymap.ts";
export {
  exitSuccess,
  noReplacementChars,
} from "@antithesishq/bombadil/terminal/defaults/properties";

function mode(): string | null {
  const badge =
    /^\s*(NORMAL|DETAIL|FILTER|DESCRIBE|BOOKMARK|REBASE|SQUASH|CHECK|CONFIRM|COMMAND)\b/;
  for (const row of rows().slice(-8).reverse()) {
    const match = row.match(badge);
    if (match) return match[1];
  }
  return null;
}

export const modeShown = modeAlwaysShown(mode);
export const escapeReturnsToNormal = escapeReturnsTo("NORMAL", mode);

// The bottom row always lists the keys that work.
export const hintsShown = always(
  settles(() => (rows().at(-1) ?? "").trim() !== ""),
);

export const typing = keys(["r", "s", "/", "c", "a", ":"], ["q"]);
