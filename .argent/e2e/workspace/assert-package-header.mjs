import { descriptionLines } from "./ax.mjs";

const lines = descriptionLines();
const header = lines.filter((line) => line.includes('value="Package Dependencies"'));
if (header.length !== 1) throw new Error("Package Dependencies rows: " + header.length);
const headerIndex = lines.indexOf(header[0]);
const topRows = [];
for (let index = 0; index < lines.length; index++) {
  if (/^ {14}AXRow\b/.test(lines[index])) topRows.push(index);
}
if (!topRows.length) throw new Error("no top-level navigator rows");
if (topRows[topRows.length - 1] > headerIndex) throw new Error("Package Dependencies is not the last top-level row");
const next = topRows.find((index) => index > headerIndex);
const section = lines.slice(headerIndex, next ?? lines.length).join("\n");
if (!section.includes('value="Package Dependencies"')) throw new Error("header outside top-level rows");
console.log("Package Dependencies is the last top-level row");