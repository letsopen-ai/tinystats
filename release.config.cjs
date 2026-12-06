// semantic-release owns TinyStats versioning, tags and GitHub releases.
// The local plugin turns the computed next version into a reviewed release
// commit, builds/signs the universal app, and publishes the verified assets.
module.exports = {
  branches: ["main"],
  repositoryUrl: "https://github.com/letsopen-ai/tinystats.git",
  tagFormat: "v${version}",
  plugins: [
    "@semantic-release/commit-analyzer",
    "@semantic-release/release-notes-generator",
    ["@semantic-release/changelog", { "changelogTitle": "# Changelog" }],
    "./scripts/semantic-release-plugin.cjs",
  ],
};
