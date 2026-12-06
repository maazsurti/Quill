import { execFileSync } from "node:child_process";
import { device } from "./ax.mjs";

const text = execFileSync("argent", ["run", "menu-bar", "--udid", device().id, "--action", "list"], {
  encoding: "utf8",
  timeout: 20000,
});
const line = text.split("\n").find((row) => row.includes("Show Document Items"));
if (!line) throw new Error("Navigate has no Show Document Items item");
if (!/Show Document Items\s+control\+6/.test(line)) {
  throw new Error('Show Document Items has the wrong shortcut: "' + line.trim() + '"');
}
console.log("verified Show Document Items uses control+6");
