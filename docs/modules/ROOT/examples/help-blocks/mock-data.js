// Command sets for the help-blocks mocks (revision 3).
// path: from "path --help" 0.3.9 with Ryan's 2026-12-14 edits (where-patcher, no pathman row on the path landing).
// forge: invented (60 commands in 10 groups).
const R = (left, right) => ({ left, right });
const grp = (path, heading, cmds) => ({ kind: "commands", path, heading, rows: cmds.map(([l, r]) => R(path + " " + l, r)) });
const stdTopics = ["compatibility", "Shells where a spelling does not reach the program"];
const infoTopic = ["info", "Conformance, ProHelp status, version, license, repository, issues"];

const path = { name: "path", version: "0.3.9", summary: "Windows PATH management, overflow auto-shimming, and shim-aware lookup",
  prohelpInstalled: false, conforms: true, blocks: [
  { kind: "usage", heading: "Usage", path: "usage", rows: [R("path <command> [args...]", ""), R("path -- <cmd>", "Shim-aware command lookup (same as path which <cmd>)"), R("path <cmd>", "Shorthand for path -- <cmd>")] },
  { kind: "commands", heading: "Core PATH commands", path: "core", rows: [
    R("view", "List every Registry PATH entry with its priority"), R("status [--json]", "PATH health: truncation, Explorer hook, shim priority"),
    R("add <path> [--system]", "Add an entry"), R("remove <path|index>", "Remove an entry by path or 1-based index"), R("move <path|index> <new-index>", "Change an entry's priority")] },
  grp("extend", "Extended PATH", [["sync [flags]", "Shim overflowed and extended dirs into <shim-dir>\\auto"], ["watch [--poll=30]", "Watch the Registry and re-sync on change"],
    ["add <dir>", "Register a dir without growing Registry PATH"], ["remove <dir>", "Unregister a dir"], ["list", "Extended dirs and overflow classification"],
    ["conflicts [--json]", "Duplicate or shadowed binaries from sync"], ["clear [--scope=user|machine]", "Remove all pathman-auto shims"]]),
  { kind: "commands", heading: "Shims and lookup", path: "shims", rows: [
    R("shim ensure-path [--scope=...]", "Put <shim-dir> and <shim-dir>\\auto at PATH 0 and 1"), R("shim pin <cmd> <target> [--force]", "Pin a shim that overrides duplicates"),
    R("which <cmd> [--all] [--resolve] [--json]", "Shim-aware lookup (also: where, --)"),
    R("where-patcher <patch|unpatch|status|reset-notice|test-notice> [--machine]", "Fix PowerShell's where alias, with an optional cross-shell where.exe notice"),
    R("shell-hook <pwsh|bash|nushell>", "Print a shell helper for shim-aware which")] },
  ],
  topics: [["usage", "The landing page: usage and every command (same as path help)"], ["extend", "How overflow shimming works, thresholds, scopes, conflicts"],
    ["shims", "Shim directories, .shim.kdl manifests, lookup order"], ["where-patcher", "What the PowerShell where patch changes and how to undo it"],
    stdTopics, infoTopic, ["examples", "Common tasks, start to finish"]],
  info: [["Version", "0.3.9"], ["Copyright", "(c) DevCentr. License: MIT"], ["Home", "https://devcentr.org"], ["Repository", "https://github.com/dev-centr/pathman"], ["Issues", "https://github.com/dev-centr/pathman/issues"], ["Also installed as", "pathman (for cmd.exe, Nushell, and scripts, where path is a built-in)"]],
};

const libtoolbox = { name: "libtoolbox", version: "0.1.0", summary: "Browse and pick the libraries developers reach for in each ecosystem",
  prohelpInstalled: true, conforms: true, blocks: [
  { kind: "usage", heading: "Usage", path: "usage", rows: [R("libtoolbox <command> [options]", "A library id is the short name in the first column of list")] },
  { kind: "commands", heading: "Commands", path: "commands", rows: [
    R("list [--ecosystem E] [--collection C] [-q TEXT] [--saved] [--json]", "List libraries; * marks My toolbox"),
    R("show <id> [--json]", "Summary, links, install commands, related libraries"), R("save <id> / unsave <id>", "Add to or remove from My toolbox"),
    R("sync", "Reload the catalog from its providers"), R("engine run|status|stop [--json]", "Run, check, or stop the engine")] },
  ],
  topics: [["usage", "The landing page (same as libtoolbox help)"], ["engine", "The headless engine, its HTTP API, and where data lives"], ["environment", "Environment variables"], stdTopics, infoTopic, ["examples", "The commands to try first"]],
  info: [["Version", "0.1.0"], ["Repository", "https://github.com/dev-centr/library-toolbox"], ["Issues", "https://github.com/dev-centr/library-toolbox/issues"]],
};

const forge = { name: "forge", version: "4.2.0", summary: "One command line for repositories, reviews, builds, releases, and deployments on a Forge server",
  prohelpInstalled: true, conforms: true, blocks: [
  { kind: "usage", heading: "Usage", path: "usage", rows: [R("forge <command> [options]", "Most commands act on the repository in the current folder")] },
  grp("auth", "Sign-in", [["login", "Sign in to a server"], ["logout", "Sign out"], ["status", "Who you are, on which server"], ["token", "Print the current token"]]),
  grp("repo", "Repositories", [["clone <repo>", "Clone a repository"], ["create <name>", "Create a repository"], ["list", "Repositories you can see"], ["view [<repo>]", "Description, README, stats"], ["fork <repo>", "Fork into your account"], ["rename <new>", "Rename"], ["archive", "Make read-only"], ["delete", "Delete (asks first)"]]),
  grp("branch", "Branches", [["list", "Branches with their last build"], ["create <name>", "Create from HEAD"], ["delete <name>", "Delete"], ["protect <name>", "Require reviews and checks"], ["unprotect <name>", "Remove protection"], ["default <name>", "Set the default branch"]]),
  grp("pr", "Reviews", [["create", "Open a review"], ["list", "Open reviews"], ["view <n>", "One review with checks"], ["checkout <n>", "Check out its branch"], ["diff <n>", "Show the change"], ["comment <n>", "Add a comment"], ["approve <n>", "Approve"], ["merge <n>", "Merge when checks pass"], ["close <n>", "Close without merging"]]),
  grp("issue", "Issues", [["create", "Open an issue"], ["list", "Open issues"], ["view <n>", "One issue"], ["comment <n>", "Add a comment"], ["assign <n> <user>", "Assign"], ["label <n> <label>", "Add a label"], ["close <n>", "Close"]]),
  grp("ci", "Builds", [["status", "Checks for this commit"], ["watch", "Follow a running build"], ["logs <run>", "Print a build's log"], ["rerun <run>", "Run again"], ["cancel <run>", "Stop a build"], ["artifacts <run>", "Download outputs"], ["lint", "Check the pipeline file"]]),
  grp("release", "Releases", [["create <tag>", "Draft a release"], ["list", "Releases"], ["view <tag>", "Notes and assets"], ["upload <tag> <file>", "Attach a file"], ["publish <tag>", "Publish a draft"], ["delete <tag>", "Delete"]]),
  grp("deploy", "Deployments", [["create <env>", "Deploy this commit"], ["list", "Recent deployments"], ["status <id>", "Progress of one"], ["rollback <env>", "Return to the previous"], ["promote <from> <to>", "Move a build between envs"], ["logs <id>", "Deployment log"]]),
  grp("secret", "Secrets", [["set <name>", "Set from stdin"], ["list", "Names only"], ["delete <name>", "Delete"]]),
  grp("config", "Settings", [["get <key>", "Read a setting"], ["set <key> <value>", "Write a setting"], ["list", "All settings"], ["edit", "Open in your editor"]]),
  ],
  topics: [["usage", "The landing page (same as forge help)"], ["workflow", "From clone to deploy: how the commands fit together"], ["environment", "Environment variables"], ["exit-codes", "What each exit status means"], ["formatting", "--json, --template, and columns"], stdTopics, infoTopic, ["examples", "The commands a new user tries first"]],
  info: [["Version", "4.2.0"], ["Server", "https://forge.example.com"], ["Repository", "https://forge.example.com/forge/cli"], ["Issues", "https://forge.example.com/forge/cli/issues"], ["License", "Apache-2.0"]],
};

const apps = { path, libtoolbox, forge };
if (typeof module !== "undefined") module.exports = apps;
