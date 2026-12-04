import { execFileSync } from "node:child_process";

const bundle = "app.quill.Quill.e2e";
let output = "";
try {
  output = execFileSync("defaults", ["read", bundle], { encoding: "utf8" });
} catch {
  output = "";
}
for (const line of output.split("\n")) {
  const match = line.match(/^\s*"?(Quill\.fileTree\.expanded\.[^"=]+)"?\s*=/);
  if (!match) continue;
  try {
    execFileSync("defaults", ["delete", bundle, match[1].trim()], { encoding: "utf8" });
  } catch {}
}
console.log("file tree expansion reset");
