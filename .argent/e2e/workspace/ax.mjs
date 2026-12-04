import { execFileSync } from "node:child_process";

export function json(args) {
  const text = execFileSync("argent", args, { encoding: "utf8", timeout: 20000 });
  return JSON.parse(text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1));
}

export function device() {
  const devices = json(["run", "list-devices", "--json"]);
  const found = devices.devices.find((item) => item.bundleId === "app.quill.Quill.e2e");
  if (!found) throw new Error("Quill E2E Mac app is not running");
  return found;
}

export function descriptionLines() {
  return json(["run", "describe", "--udid", device().id]).description.split("\n");
}

export function menu() {
  return json(["run", "menu-bar", "--udid", device().id, "--action", "list"]);
}

function frameY(line) {
  const match = line.match(/\(([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)\)/);
  return match ? Number(match[2]) : null;
}

export function assertIconRows(expected) {
  const lines = descriptionLines();
  const titles = [];
  const icons = [];
  for (const line of lines) {
    const title = line.match(/AXStaticText value="([^"]+)"/);
    if (title) titles.push({ name: title[1], y: frameY(line) });
    const icon = line.match(/AXStaticText id="file\.row\.([^"]+)"/);
    if (icon) icons.push({ kind: icon[1], y: frameY(line) });
  }
  const failures = [];
  for (const [name, kind] of expected) {
    const title = titles.find((item) => item.name === name);
    if (!title || title.y === null) {
      failures.push(name + ": row is not visible");
      continue;
    }
    const icon = icons.find((item) => Math.abs(item.y - title.y) < 0.008);
    if (!icon) {
      failures.push(name + ": no icon cell at row position " + title.y);
      continue;
    }
    if (icon.kind !== kind) failures.push(name + ": expected " + kind + ", got " + icon.kind);
  }
  if (failures.length) throw new Error(failures.join("\n"));
  console.log("verified " + expected.length + " file icon kinds");
}