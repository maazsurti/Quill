import { descriptionLines } from "./ax.mjs";

export function menuTitles() {
  const titles = descriptionLines()
    .filter((line) => line.includes("AXMenuItem"))
    .map((line) => {
      const quoted = line.match(/AXMenuItem\s+"([^"]+)"/);
      const valued = line.match(/value="([^"]+)"/);
      return quoted ? quoted[1] : valued ? valued[1] : "";
    })
    .filter(Boolean);
  return Array.from(new Set(titles));
}

export function expect(condition, message) {
  if (!condition) throw new Error(message);
}
