import { menuTitles, expect } from "./scheme-ax.mjs";

const titles = menuTitles();
const gamma = titles.indexOf("Gamma");
const alpha = titles.indexOf("Alpha");
const beta = titles.indexOf("Beta");
expect(gamma >= 0, "Gamma missing from scheme menu: " + titles.join(","));
expect(alpha >= 0, "Alpha missing from scheme menu: " + titles.join(","));
expect(beta < 0, "hidden scheme Beta appears in scheme menu: " + titles.join(","));
expect(gamma < alpha, "scheme menu order " + titles.join(","));
console.log("scheme menu order: " + titles.join(","));