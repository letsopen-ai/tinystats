// semantic-release computes the next version and release notes for the reviewed
// release PR. Signing, tagging and publication happen only after that PR merges.
module.exports = {
  branches: ["main"],
  repositoryUrl: "https://github.com/letsopen-ai/tinystats.git",
  tagFormat: "v${version}",
  plugins: [
    "@semantic-release/commit-analyzer",
    "@semantic-release/release-notes-generator",
  ],
};
