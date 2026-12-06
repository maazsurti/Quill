import { descriptionLines } from "./ax.mjs";

function frame(line) {
  const match = line.match(/\(([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)\)/);
  return match ? { x: Number(match[1]), y: Number(match[2]), w: Number(match[3]), h: Number(match[4]) } : null;
}

const rows = [];
for (const line of descriptionLines()) {
  const id = line.match(/id="documentItems\.row\.(\d)\.(\d+)"/);
  if (!id) continue;
  const f = frame(line);
  if (f) rows.push({ level: Number(id[1]), index: Number(id[2]), x: f.x });
}

const parents = rows.filter((row) => row.level === 0);
const members = rows.filter((row) => row.level === 1);
if (parents.length === 0) throw new Error("no top-level symbol rows are visible");
if (members.length < 2) throw new Error("expected nested members, found " + members.length);

const parentX = Math.min(...parents.map((row) => row.x));
for (const member of members) {
  if (member.x <= parentX) {
    throw new Error("member row " + member.index + " x=" + member.x + " is not indented past parent x=" + parentX);
  }
}
console.log("verified " + members.length + " indented member rows");
