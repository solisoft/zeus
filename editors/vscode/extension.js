// Zeus for VS Code: starts `zeus lsp`, which does all the rest.

const fs = require("fs");
const os = require("os");
const path = require("path");
const vscode = require("vscode");
const { LanguageClient } = require("vscode-languageclient/node");

let client;

/** The command of the settings, or the first one that is installed. */
function find() {
  const chosen = vscode.workspace.getConfiguration("zeus").get("path");
  if (chosen) return chosen;

  const name = process.platform === "win32" ? "zeus.exe" : "zeus";
  const home = [".local", ".cargo"].map((folder) => path.join(os.homedir(), folder, "bin"));
  const folders = (process.env.PATH ?? "").split(path.delimiter).filter(path.isAbsolute);
  return [...folders, ...home].map((folder) => path.join(folder, name)).find((file) => fs.existsSync(file));
}

async function start() {
  const command = find();
  if (!command) {
    const install = "How to install it";
    const answer = await vscode.window.showWarningMessage("The `zeus` command is not installed.", install);
    if (answer === install) vscode.env.openExternal(vscode.Uri.parse("https://zeus.solisoft.net/docs"));
    return;
  }
  const documents = [
    { scheme: "file", language: "zeus" },
    { scheme: "untitled", language: "zeus" },
  ];
  client = new LanguageClient("zeus", "Zeus", { command, args: ["lsp"] }, { documentSelector: documents });
  try {
    await client.start();
  } catch (error) {
    client = undefined;
    vscode.window.showErrorMessage(`\`${command} lsp\` does not start. It exists since Zeus 0.7. ${error.message}`);
  }
}

async function stop() {
  const old = client;
  client = undefined;
  await old?.stop().catch(() => {});
}

async function restart() {
  await stop();
  await start();
}

exports.activate = (context) => {
  context.subscriptions.push(
    vscode.commands.registerCommand("zeus.restart", restart),
    vscode.workspace.onDidChangeConfiguration((change) => change.affectsConfiguration("zeus.path") && restart()),
  );
  // Not awaited: the question about a missing command can stay open.
  start();
};
exports.deactivate = stop;
