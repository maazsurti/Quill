import { descriptionLines } from "./ax.mjs";

const lines = descriptionLines();
const tree = lines.findIndex((line) => line.includes('id="FileTree"'));
if (tree < 0) throw new Error("FileTree is not visible");
const trailing = lines.slice(tree);
const rows = trailing.filter((line) => /^ {14}AXRow\b/.test(line));
if (rows.length < 2) throw new Error("expected populated navigator, found " + rows.length + " rows");
if (trailing.some((line) => line.includes("Package Dependencies"))) throw new Error("Package Dependencies row exists");
console.log("no Package Dependencies row in " + rows.length + " navigator rows");