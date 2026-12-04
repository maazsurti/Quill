import { execFileSync } from "node:child_process";
import { device, descriptionLines } from "./ax.mjs";

function frame(line) {
  const match = line.match(/\(([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)\)/);
  return match ? { x: Number(match[1]), y: Number(match[2]), w: Number(match[3]), h: Number(match[4]) } : null;
}

const header = descriptionLines().find((line) => line.includes('id="navigator.packageDependencies"'));
if (!header) throw new Error("Package Dependencies header is not visible");
const f = frame(header);
execFileSync("argent", ["run", "gesture-tap", "--udid", device().id,
  "--x", String(f.x + f.w / 2), "--y", String(f.y + f.h / 2)], { encoding: "utf8", timeout: 20000 });
console.log("tapped Package Dependencies header");
