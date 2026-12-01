const fs = require("fs");
const os = require("os");
const vscode = require("vscode");

// Touched by bin/vscode-quickopen after focusing a window. Every window watches
// it and only the focused one reacts. This is much faster than going through
// `code --open-url`, whose CLI takes about a second to start.
const TRIGGER_DIR = process.env.XDG_RUNTIME_DIR || os.tmpdir();
const TRIGGER_FILE = "vscode-quickopen-clipboard";

// Turn a copied path reference into something Quick Open matches:
// `src/foo.rs:42`, "a/src/foo.rs", file:///x/foo.rs#L42, (foo.rs:3:5). ...
function clean(text) {
  let s = text.trim().split(/\r?\n/)[0].trim();
  s = s.replace(/^file:\/\//, "");
  s = s.replace(/#L(\d+)(?:C(\d+))?(?:-L?\d+)?$/, (_, l, c) => (c ? `:${l}:${c}` : `:${l}`));
  // Surrounding quotes, backticks and brackets, and trailing punctuation
  for (let prev = null; prev !== s; ) {
    prev = s;
    s = s.replace(/^[`'"([{<]+/, "").replace(/[`'")\]}>.,;:!?]+$/, "");
  }
  // git diff prefixes and ./
  s = s.replace(/^(?:[ab]\/|\.\/)/, "");
  // Absolute paths inside the workspace become relative
  for (const folder of vscode.workspace.workspaceFolders ?? []) {
    const root = folder.uri.fsPath.replace(/\/$/, "") + "/";
    if (s.startsWith(root)) {
      s = s.slice(root.length);
      break;
    }
  }
  return s;
}

async function quickOpenClipboard() {
  const text = clean(await vscode.env.clipboard.readText());
  await vscode.commands.executeCommand("workbench.action.quickOpen", text);
}

// The trigger can arrive before VS Code hears that the window got focus
function whenFocused(timeoutMs) {
  if (vscode.window.state.focused) return Promise.resolve(true);
  return new Promise((resolve) => {
    const sub = vscode.window.onDidChangeWindowState((state) => {
      if (state.focused) done(true);
    });
    const timer = setTimeout(() => done(false), timeoutMs);
    function done(focused) {
      sub.dispose();
      clearTimeout(timer);
      resolve(focused);
    }
  });
}

function activate(context) {
  // A touch can fire several events (create, attrib)
  let last = 0;
  const watcher = fs.watch(TRIGGER_DIR, async (_event, filename) => {
    if (filename !== TRIGGER_FILE || Date.now() - last < 200) return;
    last = Date.now();
    if (await whenFocused(300)) await quickOpenClipboard();
  });
  context.subscriptions.push({ dispose: () => watcher.close() });
}

module.exports = { activate, clean };
