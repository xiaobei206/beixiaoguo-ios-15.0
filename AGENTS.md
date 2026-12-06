# Repository-wide Agent Rules

## Mandatory delivery and release contract

These rules apply to every assistant, agent, Rotator, and maintainer working in this repository.

1. **Discover before editing.** Before changing code, inspect the live default branch, project instructions, current handoff, version source, CI workflows, release/tag conventions, required secrets, and existing GitHub Releases. Never assume that another repository uses the same release process.
2. **Keep delivery states separate.** Report these independently: source committed, CI passed, build artifact generated, Git tag created, GitHub Release published, assets verified, and real-device/manual acceptance completed. A success in one state does not imply success in the next.
3. **Release is not optional when requested.** A task requesting a release is incomplete until a non-draft, non-prerelease GitHub Release exists for the intended version, its tag resolves to the exact tested commit, and every required installable/archive/checksum asset is present and non-empty. If the built-in Actions token receives 403 when creating the release, inspect the exact failing request, effective token permissions, Actions policy, repository rulesets, and event context before changing credentials. Do not invent a required secret or ask the user to configure a PAT until the blocker is demonstrated and the user agrees; never repeat the same failing token path without a change.
4. **Verify the actual artifact.** Inspect the packaged app metadata (bundle ID, marketing version, build number, deployment target, and architecture) and verify SHA-256 values. Never infer an artifact version from its filename alone.
5. **Verify remotely after publishing.** Re-read the GitHub Release and tag from GitHub after the publish job. Record the Release URL, tag target commit, asset names/sizes, workflow run URL, and checksum. A successful CI run or an uploaded Actions artifact is not a formal Release.
6. **Do not hide blockers.** If tests, signing, credentials, release permissions, device testing, or the publish job block release, state exactly which gate is blocked. Do not say "released", "delivered", or "complete" until the remote checks above pass.
7. **No silent version reuse.** Never overwrite an existing version tag with a different source commit. If the intended release version/tag already exists, stop and resolve the version decision explicitly.
8. **Close the loop in-repository.** Update the relevant changelog, build/install guide, release process, and handoff with the exact commit, workflow run, Release URL, asset verification, and remaining acceptance work.

## Required final-response fields for release work

- Version and build number
- Source commit SHA
- CI workflow run URL and final conclusion
- Git tag and exact target commit
- Formal GitHub Release URL and draft/prerelease state
- Required asset verification and SHA-256
- Explicit real-device/manual acceptance status

If any item is not verified, label it **not verified** and do not present the task as a completed release.
