"use strict";

const { execFileSync } = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");

function run(command, args, cwd) {
  return execFileSync(command, args, {
    cwd,
    encoding: "utf8",
    stdio: ["ignore", "pipe", "inherit"],
  }).trim();
}

function git(cwd, ...args) {
  return run("git", args, cwd);
}

module.exports = {
  async prepare(_config, { cwd, nextRelease }) {
    const bumped = JSON.parse(
      run("python3", ["scripts/semantic_release_bump.py", nextRelease.version], cwd),
    );

    git(cwd, "add", "VERSION", "Resources/Info.plist", "CHANGELOG.md");
    git(
      cwd,
      "-c",
      "user.name=TinyStats Release",
      "-c",
      "user.email=noreply@github.com",
      "commit",
      "-m",
      "chore(release): " + nextRelease.version,
    );

    run(
      "python3",
      ["scripts/semantic_release_build.py", String(bumped.version), String(bumped.build)],
      cwd,
    );
    const built = JSON.parse(
      fs.readFileSync(path.join(cwd, "build/build-result.json"), "utf8"),
    );

    // Push only after the signed build succeeds, so a failed notarization leaves
    // main untouched and a workflow retry can start from the triggering commit.
    git(
      cwd,
      "-c",
      "credential.helper=",
      "-c",
      "credential.helper=!gh auth git-credential",
      "push",
      "origin",
      "HEAD:main",
    );
    nextRelease.gitHead = git(cwd, "rev-parse", "HEAD");

    fs.writeFileSync(path.join(cwd, "build/release-notes.md"), nextRelease.notes || "");
    fs.writeFileSync(
      path.join(cwd, "build/semantic-release.json"),
      JSON.stringify({ ...bumped, ...built, tag: nextRelease.gitTag }, null, 2) + "\n",
    );
  },

  async publish(_config, { cwd, nextRelease }) {
    const url = run(
      "python3",
      [
        "scripts/semantic_release_publish.py",
        String(nextRelease.version),
        nextRelease.gitTag,
        "build/release-notes.md",
      ],
      cwd,
    );
    return { name: nextRelease.gitTag, url };
  },
};
