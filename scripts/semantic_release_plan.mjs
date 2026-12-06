// Decide before the macOS toolchain whether main has a releasable commit.
// Runs semantic-release in dry-run mode; it never writes, tags or signs.
import fs from "node:fs";
import semanticRelease from "semantic-release";

const result = await semanticRelease(
  { dryRun: true, branches: ["main"] },
  { cwd: process.cwd(), env: process.env },
);
const release = Boolean(result && result.nextRelease);
fs.appendFileSync(process.env.GITHUB_OUTPUT, `release=${release}\n`);
process.stdout.write(
  release ? `Planned release ${result.nextRelease.version}\n` : "No releasable commits.\n",
);
