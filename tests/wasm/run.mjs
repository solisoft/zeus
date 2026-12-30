// Runs the modules it is given. Each one leaves what it prints in a file beside
// it, with the error that stops it, as `zeus run` shows it.
import { writeFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

for (const file of process.argv.slice(2)) {
  const { default: zeus } = await import(pathToFileURL(file));
  await zeus.cores; // a module without a parallel loop has none
  let text = "";
  zeus.print = (lines) => (text += lines + "\n");
  try {
    zeus.run();
  } catch (e) {
    if (!(e instanceof zeus.Error)) throw e;
    text += `error: ${e.message.replace(/ at \S+$/, "")}\n`;
    if (e.line) text += `  --> ${e.file}:${e.line}:${e.column}\n`;
  }
  writeFileSync(file + ".out", text);
}
