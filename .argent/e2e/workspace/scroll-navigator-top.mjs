import { execFileSync } from "node:child_process";
import { descriptionLines, device } from "./ax.mjs";

const id = device().id;
function hasHeader() {
  return descriptionLines().some((line) => line.includes('value="Package Dependencies"'));
}
for (const deltaY of [-2, -2, 2, 2, -5, 5]) {
  if (hasHeader()) break;
  execFileSync("argent", ["run", "gesture-scroll", "--udid", id,
    "--x", "0.1", "--y", "0.4", "--deltaY", String(deltaY)], { encoding: "utf8", timeout: 20000 });
}
if (!hasHeader()) throw new Error("Package Dependencies header is not visible");
console.log("navigator scrolled to the Package Dependencies header");
