import { execFileSync } from "node:child_process";
import { device, descriptionLines } from "./ax.mjs";

function disclosureFor(name) {
  const lines = descriptionLines();
  const row = lines.findIndex((line) => line.includes('AXStaticText value="' + name + '"'));
  if (row < 0) throw new Error(name + " row is not visible");
  for (let index = row + 1; index < lines.length; index++) {
    const line = lines[index];
    if (/^ {14}AXRow\b/.test(line)) break;
    const match = line.match(/AXDisclosureTriangle value="([01])".*\(([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)\)/);
    if (match) {
      const x = Number(match[2]) + Number(match[4]) / 2;
      const y = Number(match[3]) + Number(match[5]) / 2;
      return { expanded: match[1] === "1", x, y };
    }
  }
  throw new Error(name + " has no disclosure triangle");
}

const id = device().id;
for (const name of ["LocalCore", "Dependencies"]) {
  const triangle = disclosureFor(name);
  if (!triangle.expanded) {
    execFileSync("argent", ["run", "gesture-tap", "--udid", id, "--x", String(triangle.x), "--y", String(triangle.y)], {
      encoding: "utf8",
      timeout: 20000,
    });
    execFileSync("argent", ["run", "await-ui-element", "--udid", id, "--condition", "visible", "--selector-json", JSON.stringify({ text: name === "LocalCore" ? "Dependencies" : "NestedKit" }), "--timeoutMs", "5000"], {
      encoding: "utf8",
      timeout: 20000,
    });
  }
}
console.log("package folders expanded");