import { descriptionLines } from "./ax.mjs";

const tree = descriptionLines().join("\n");
const hidden = [".git", "node_modules", "build", "Pods", "Carthage", "__pycache__"];
const found = hidden.filter((name) => tree.includes('value="' + name + '"'));
if (found.length) throw new Error("hidden paths shown in navigator: " + found.join(","));
console.log("navigator hides " + hidden.length + " excluded paths");