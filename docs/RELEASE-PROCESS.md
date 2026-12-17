# Release Process and Completion Gate

## Purpose

A green CI build is not a published release. This repository treats source, build, tag, Release, assets, and device acceptance as separate states. The release job itself must fail if the remote Release is incomplete or points to another commit.

## Verified release record: v1.0.70

- Release: https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.70; tag `v1.0.70` resolves to the exact tested commit `c7d7cb571f19221ad82cea16fdd69536fa42ffa1`; `draft=false`, `prerelease=false`. Published 2026-12-17.
- Workflow: [Run #49989349290](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/49989349290); `test-and-build=success` and `publish-release=success`. The build validated iOS 15.0 compatibility, Swift tests, live anonymous SDK smoke test, Simulator Release, device Archive, IPA packaging and artifact upload.
- SDK: SwiftPM locked to `openhongguo v1.1.3`.
- IPA metadata read from the actual packaged `Info.plist`: Bundle ID `com.xiaobei206.beixiaoguo`, display name `贝小果`, marketing version `1.0.70`, build `70`, MinimumOSVersion `15.0`, platform `iPhoneOS`, architecture `arm64`. The IPA is unsigned by CI and must be re-signed/installed by SideStore using the user's Apple Account.
- Verified IPA: `Beixiaoguo-iOS-15.0-v1.0.70.ipa` (7,446,218 bytes), SHA-256 `ff30397f1c13c5ab2607e57d44019387db037f1afb4162c3137c5f2680038db3`. This hash matches both the Release asset API digest and the independently extracted workflow artifact.
- All seven required Release assets exist, report state `uploaded`, and are non-empty: IPA (7,446,218), Device Archive ZIP (12,668,535), Simulator app ZIP (14,142,315), `INSTALL.md` (7,231), `IPA-STATUS.txt` (259), `RELEASE-NOTES.md` (1,607), and `SHA256SUMS.txt` (554 bytes).
- The six entries in `SHA256SUMS.txt` were recomputed against the downloaded workflow artifact; all passed `sha256sum -c`. Manifest SHA-256: `86eefea419794f86b15a6a03384d70aa8b2ce74dd3c2b764024d366dcc62756c`, matching the published asset digest.
- Real iPhone install/SideStore re-sign, AV playback, A/B transition continuity/audio handoff, cross-season continuation, PiP/background recovery and memory-pressure acceptance are **not yet verified** by CI; they still require physical-device testing.

## Verified release record: v1.0.56

- Release: https://github.com/xiaobei206/beixiaoguo-ios-15.0/releases/tag/v1.0.56; tag `v1.0.56` targets tested commit `1107e1130ebf14ee98e16765cb3a508c333a4649`; `draft=false`, `prerelease=false`.
- Workflow: [Run #47943530266](https://github.com/xiaobei206/beixiaoguo-ios-15.0/actions/runs/47943530266); `test-and-build=success`, `publish-release=success`.
- SDK: `openhongguo @ 1.0.8`; SwiftPM downloaded the release XCFramework and accepted the manifest checksum.
- IPA metadata verified from the published CI artifact: Bundle ID `com.xiaobei206.beixiaoguo`, display name `贝小果`, version `1.0.56`, build `56`, minimum iOS `15.0`, architecture `arm64`.
- Seven required Release assets are present and non-empty. IPA SHA-256 `968ddb971035fe102989e2440d462dce7f577a30dcab7fc941ab42e461169833`; SHA256SUMS manifest SHA-256 `14fe02dfac544c7403b66a6baf60786a0c9c23ec20f1a743298bb1ce5efd909a`. Every listed checksum was independently recomputed from the uploaded workflow artifact and matched.
- Physical-device and SideStore re-sign/install acceptance remains pending; the IPA is intentionally unsigned by CI.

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

The publish job uses the built-in `GITHUB_TOKEN`, with job-level `contents: write` permission. No user-created `RELEASE_TOKEN` secret is required.

If GitHub returns HTTP 403, do not add a personal access token as the first reaction. First inspect the failed request, effective job permissions, repository/organization Actions policy, rulesets, and whether the run is using the intended repository. Only if the repository's approved policy explicitly requires a separate credential should a maintainer configure one, and that decision must be documented before changing the workflow.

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
