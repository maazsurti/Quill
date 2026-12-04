import { descriptionLines } from "./ax.mjs";

function frame(line) {
  const match = line.match(/\(([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)\)/);
  return match ? { x: Number(match[1]), y: Number(match[2]), w: Number(match[3]), h: Number(match[4]) } : null;
}

const lines = descriptionLines();
const header = lines.find((line) => line.includes('value="Package Dependencies"'));
const headerY = frame(header)?.y;
if (headerY === undefined) throw new Error("header is not visible");
for (const name of ["Alamofire", "SwiftTerm"]) {
  const row = lines.find((line) => line.includes('AXStaticText value="' + name + '"'));
  if (!row) throw new Error(name + " is not listed under Package Dependencies");
  const f = frame(row);
  if (!f || f.y <= headerY) throw new Error(name + " is not below the section header");
}
console.log("packages are listed under the Package Dependencies header");
