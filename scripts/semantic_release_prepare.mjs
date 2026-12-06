// Prepare a reviewed release PR: semantic-release computes the version and
// notes from Conventional Commits, then this script advances VERSION/Info.plist
// and prepends the generated notes to CHANGELOG.md. It never tags or publishes.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import semanticRelease from "semantic-release";

function output(key, value) {
  fs.appendFileSync(process.env.GITHUB_OUTPUT, `${key}=${value}\n`);
}

function run(command, args) {
  return execFileSync(command, args, { encoding: "utf8" }).trim();
}

function parse(version) {
  const match = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/.exec(version);
  if (!match) throw new Error(`Invalid version: ${version}`);
  return match.slice(1).map(Number);
}

function compare(left, right) {
  const a = parse(left);
  const b = parse(right);
  for (let index = 0; index < 3; index += 1) {
    if (a[index] !== b[index]) return a[index] - b[index];
  }
  return 0;
}

const current = fs.readFileSync("VERSION", "utf8").trim();
const tags = run("git", ["tag", "--list", "v*", "--sort=-v:refname"])
  .split("\n")
  .map((tag) => tag.trim())
  .filter((tag) => /^v\d+\.\d+\.\d+$/.test(tag));
const latest = tags.length ? tags[0].slice(1) : "0.0.0";

// A prepared version already on main means the release PR merged and the tag
// workflow is responsible; do not prepare a second, identical PR.
if (compare(current, latest) > 0) {
  process.stdout.write(`Prepared version ${current} is pending release.\n`);
  output("release", "false");
  process.exit(0);
}
if (compare(current, latest) < 0) {
  throw new Error(`VERSION ${current} is older than the latest tag v${latest}`);
}

const result = await semanticRelease(
  { dryRun: true, branches: ["main"] },
  { cwd: process.cwd(), env: process.env },
);
if (!result || !result.nextRelease) {
  process.stdout.write("No releasable commits.\n");
  output("release", "false");
  process.exit(0);
}

const { version, notes } = result.nextRelease;
if (compare(version, current) <= 0) {
  process.stdout.write("No version advance is required.\n");
  output("release", "false");
  process.exit(0);
}

execFileSync("python3", ["scripts/semantic_release_bump.py", version], {
  stdio: "inherit",
});
fs.mkdirSync("build", { recursive: true });
fs.writeFileSync("build/release-notes.md", `${(notes || "").trim()}\n`);

const title = "# Changelog";
const changelog = fs.readFileSync("CHANGELOG.md", "utf8").trim();
const body = changelog.startsWith(title) ? changelog.slice(title.length).trim() : changelog;
fs.writeFileSync(
  "CHANGELOG.md",
  `${title}\n\n${(notes || "").trim()}\n\n${body ? `${body}\n` : ""}`,
);

output("release", "true");
output("version", version);
process.stdout.write(`Prepared ${version}.\n`);
