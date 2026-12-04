import { execFileSync } from "node:child_process";

const expected = [
  ["New Project…", "command+shift+n"],
  ["New Tab", "command+t"],
  ["Open Quickly…", "command+shift+o"],
  ["Save", "command+s"],
  ["Save All", "command+option+s"],
  ["Find…", "command+f"],
  ["Find Next", "command+g"],
  ["Find Previous", "command+shift+g"],
  ["Replace…", "command+option+f"],
  ["Go to Line…", "command+l"],
  ["Toggle Comment", "command+/"],
  ["Show Quick Help", "command+control+?"],
  ["Files", "command+1"],
  ["Issues", "command+2"],
  ["Changes", "command+3"],
  ["History", "command+4"],
  ["Show/Hide Navigator", "command+0"],
  ["Show Next Tab", "command+shift+]"],
  ["Show Previous Tab", "command+shift+["],
  ["Go Back", "command+control+arrow-left"],
  ["Go Forward", "command+control+arrow-right"],
  ["Simulators", "command+shift+2"],
  ["Build", "command+b"],
  ["Run", "command+r"],
  ["Run Without Building", "command+control+r"],
  ["Test", "command+u"],
  ["Stop", "command+."],
  ["Clean Build Folder", "command+shift+k"],
  ["Show Terminal", "control+`"],
  ["Show/Hide Console", "command+shift+y"],
  ["Activate Console", "command+shift+c"],
  ["Clear Console", "command+k"],
  ["Bigger", "command++"],
  ["Smaller", "command+-"],
  ["Actual Size", "command+control+0"],
];

function json(args) {
  const text = execFileSync("argent", args, { encoding: "utf8", timeout: 20000 });
  return JSON.parse(text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1));
}

function parseRow(raw) {
  const clean = raw.trim()
    .replace(/\s+\[(?:disabled|checked)\]/g, "")
    .replace(/\s+id="[^"]+"/g, "");
  const split = clean.lastIndexOf("  ");
  if (split < 0) return { title: clean, shortcut: "" };
  return { title: clean.slice(0, split).trim(), shortcut: clean.slice(split + 2).trim() };
}

const devices = json(["run", "list-devices", "--json"]);
const device = devices.devices.find((item) => item.bundleId === "app.quill.Quill.e2e");
if (!device) throw new Error("Quill E2E Mac app is not running");
const menu = json(["run", "menu-bar", "--udid", device.id, "--action", "list"]);
const rows = menu.menuBar.map(parseRow);
const failures = [];
for (const [title, shortcut] of expected) {
  const matches = rows.filter((row) => row.title === title && row.shortcut === shortcut);
  if (matches.length !== 1) {
    const found = rows.filter((row) => row.title === title).map((row) => row.shortcut || "none");
    failures.push(title + ": expected " + shortcut + ", found " + (found.join(",") || "no row"));
  }
}
if (failures.length) throw new Error(failures.join("\n"));
console.log("verified " + expected.length + " menu shortcuts");