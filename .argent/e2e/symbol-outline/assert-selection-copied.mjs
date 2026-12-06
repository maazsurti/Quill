import { descriptionLines } from "./ax.mjs";

const field = descriptionLines().find((line) => line.includes("AXTextField") && line.includes("Find a file by name"));
if (!field) throw new Error("the Open Quickly field is not visible");
const match = field.match(/value="([^"]*)"/);
const value = match ? match[1] : "";
if (value !== "marker") throw new Error('copied selection is "' + value + '", expected "marker"');
console.log("verified the chosen symbol name was on the clipboard");
