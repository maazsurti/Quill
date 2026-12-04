import { menuTitles, expect } from "./scheme-ax.mjs";
import { descriptionLines } from "./ax.mjs";

const titles = menuTitles();
expect(titles.length === 0 || (titles.length === 1 && titles[0] === "No Schemes"), "expected no scheme menu items, got " + titles.join(","));
const text = descriptionLines().join("\n");
expect(text.includes("No Schemes"), "No Schemes placeholder missing");
console.log("no scheme items; placeholder visible");