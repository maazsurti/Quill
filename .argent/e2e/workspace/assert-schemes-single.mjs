import { menuTitles, expect } from "./scheme-ax.mjs";

const titles = menuTitles();
expect(titles.length === 1, "expected one scheme menu item, got " + titles.join(","));
expect(titles[0] === "SingleScheme", "wrong single scheme: " + titles.join(","));
console.log("single scheme: " + titles.join(","));