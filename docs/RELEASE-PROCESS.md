# Release Process and Completion Gate

## Purpose

A green CI build is not a published release. This repository treats source, build, tag, Release, assets, and device acceptance as separate states. The release job itself must fail if the remote Release is incomplete or points to another commit.

## Version source

- `.release-version` is the canonical marketing version.
- `project.yml` `MARKETING_VERSION` must match `.release-version`.
- The Xcode-generated app must be checked after packaging for bundle ID, marketing version, build number, minimum iOS version, and arm64 architecture.
- A tag named `vX.Y.Z` must match `.release-version` exactly.

## CI and release triggers

- A push to `main` runs tests, simulator build, device archive, IPA packaging, and artifact upload. This does **not** create a formal GitHub Release.
- A push of a version tag such as `v1.0.49` runs the same complete test/build pipeline and publishes the formal Release only after all required jobs pass.
- `workflow_dispatch` with `publish_release=false` is validation/build only.
- `workflow_dispatch` with `publish_release=true` explicitly requests a formal Release after CI passes.
- The legacy `publish-release` commit-message trigger remains temporarily supported for compatibility; new releases should use a matching version tag or the explicit workflow input.

## Release credentials

The built-in `GITHUB_TOKEN` failed to create v1.0.49 with HTTP 403 even though the job displayed `Contents: write`. The publish job therefore uses the repository Actions secret `RELEASE_TOKEN`, not the automatic token. Configure it under **Settings → Secrets and variables → Actions**.

Use a fine-grained personal access token limited to this repository, with **Contents: Read and write** and **Workflows: Read and write**. Store the token value only as the `RELEASE_TOKEN` secret; never put it in source code or print it in logs. The workflow fails early in the publish step with a direct message if the secret is absent. If repository policy disallows that token, adjust the token's repository access or use an approved GitHub App token with equivalent repository permissions.

## Publish job's mandatory assertions

The publish job must verify all of the following before reporting success:

1. The release version in `.release-version` matches the Xcode project marketing version.
2. For tag-triggered releases, the tag version equals the version in `.release-version`.
3. An existing tag must point to the exact commit that was built and tested. Never replace assets under a tag that points to another source revision.
4. The remote GitHub Release exists, is not a draft, and is not a prerelease.
5. The Release contains non-empty IPA, Xcode Archive, Simulator build, install guide, IPA status, release notes, and SHA-256 manifest assets.
6. The tag resolves remotely to the exact tested commit.

## Human/agent closeout checklist

Before describing a release as complete, retrieve live GitHub data and record:

- source commit SHA and workflow run conclusion;
- Git tag and tag target SHA;
- GitHub Release URL and draft/prerelease flags;
- the complete required asset list with non-zero sizes;
- IPA metadata and SHA-256;
- whether real-device playback/install acceptance has actually happened.

Real-device acceptance is a separate status. CI cannot prove playback quality, audio, sync, PiP, or SideStore installation on a physical iPhone. Do not claim those checks passed unless a human supplied or directly observed the result.

## Required wording for incomplete work

Use precise states such as:

- `CI passed; formal Release not yet published`
- `Release published; real-device acceptance pending`
- `Release blocked: <specific failed gate>`

Never call a build artifact a Release, and never use "done" as a substitute for checking the GitHub Release page/API.
