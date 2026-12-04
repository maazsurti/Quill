import { descriptionLines } from "./ax.mjs";

function frame(line) {
  const match = line.match(/\(([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)\)/);
  return match ? { x: Number(match[1]), y: Number(match[2]), w: Number(match[3]), h: Number(match[4]) } : null;
}

const lines = descriptionLines();
const ids = lines.filter((line) => line.includes('id="navigator.packageDependencies"'));
if (!ids.length) throw new Error("Package Dependencies header has no accessibility identifier");
const header = lines.find((line) => line.includes('value="Package Dependencies"'));
if (!header) throw new Error("Package Dependencies label is missing");
const headerFrame = frame(header);
if (!headerFrame) throw new Error("Package Dependencies header has no frame");
const projectRow = lines.find((line) => line.includes('AXStaticText value="project.yml"'));
if (!projectRow) throw new Error("project.yml row is missing");
const projectFrame = frame(projectRow);
if (!projectFrame || headerFrame.y <= projectFrame.y) throw new Error("header is not below the project files");
const sameRow = lines.filter((line) => {
  const other = frame(line);
  return other && Math.abs(other.y - headerFrame.y) < 0.008 && line.includes('id="file.row.');
});
if (sameRow.length) throw new Error("header is rendered as a file row");
console.log("Package Dependencies header is a separate section below the project files");
