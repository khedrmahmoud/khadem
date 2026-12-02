# Khadem Release & Launch Policy

This document defines the strict rules for **versioning**, **tagging**, **releasing**, and **launching** new versions of the Khadem ecosystem (`khadem`, `khadem_template`, and `khadem_docs`).

---

## 1. Semantic Versioning (SemVer 2.0.0)

Khadem strictly follows [Semantic Versioning 2.0.0](https://semver.org/):

`MAJOR.MINOR.PATCH[-PRERELEASE]`

| Segment | When to Increment | Examples |
| :--- | :--- | :--- |
| **MAJOR** (`X.0.0`) | Breaking public API changes, dropped Dart SDK support, or architectural overhauls. | `2.0.0` → `3.0.0` |
| **MINOR** (`x.Y.0`) | Backward-compatible new features, new CLI commands, new drivers, or deprecations. | `2.1.0` → `2.2.0` |
| **PATCH** (`x.y.Z`) | Backward-compatible bug fixes, security patches, performance fixes, or doc updates. | `2.1.0` → `2.1.1` |
| **PRERELEASE** | Unstable previews for early testing before a stable release. | `2.2.0-alpha.1`, `2.2.0-beta.1`, `2.2.0-rc.1` |

### Strict Rules
- **Never** reuse, overwrite, or delete a published version tag or pub.dev release.
- **Never** introduce breaking changes in a `MINOR` or `PATCH` release.
- Minimum Dart SDK bumps are treated as **MINOR** (if additive) or **MAJOR** (if dropping widely supported stable SDKs).

---

## 2. Git Tags & Release Branches

### Tag Format
All release tags **must** be annotated Git tags following `vX.Y.Z` (or `vX.Y.Z-<prerelease>`):

```bash
git tag -a v2.2.0 -m "Release v2.2.0"
git push origin v2.2.0
```

- Tag name must **exactly match** `version:` in `pubspec.yaml` (prefixed with `v`).
- Tags are **only** created on `main` (or on a `release/*` commit for pre-releases).

### Release Branch (`release/vX.Y.Z`)
Used to stabilize a `MINOR` or `MAJOR` release before merging to `main`:
1. Branch off `dev`: `git checkout -b release/v2.2.0 dev`
2. Allowed commits on `release/*`: bug fixes, security fixes, version bump (`pubspec.yaml`), `CHANGELOG.md`, and documentation updates. **No new features.**
3. Merge `release/v2.2.0` into `main` via PR, tag `v2.2.0` on `main`, and back-merge `main` into `dev`.

### Hotfix Branch (`hotfix/vX.Y.Z`)
Used for urgent production or security patches on the current stable release:
1. Branch off `main`: `git checkout -b hotfix/v2.1.1 main`
2. Apply fix + regression test, bump `PATCH` version in `pubspec.yaml`, update `CHANGELOG.md`.
3. Merge into `main` via PR, tag `v2.1.1` on `main`, and immediately back-merge `main` into `dev`.

---

## 3. Changelog Standard

`CHANGELOG.md` follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Every release entry must use the following section headings (omit empty sections):

```markdown
## [2.2.0] - YYYY-MM-DD

### Added
- New features and public APIs.

### Changed
- Changes in existing functionality.

### Deprecated
- Soon-to-be removed features.

### Removed
- Now-removed features (MAJOR releases only).

### Fixed
- Bug fixes.

### Security
- Vulnerability fixes and hardening.
```

---

## 4. Synchronized Ecosystem Launch Checklist

Every official Khadem release must be launched across all three repositories in order:

### Phase 1: Core Framework (`khadem`)
- [ ] All target PRs merged into `dev` and CI is green.
- [ ] Create `release/vX.Y.Z` (or `hotfix/vX.Y.Z` from `main`).
- [ ] Update `version` and `release_date` in `pubspec.yaml`.
- [ ] Finalize `CHANGELOG.md` with release date and categorized changes.
- [ ] Run full verification:
  - `dart format --output=none --set-exit-if-changed .`
  - `dart analyze --fatal-infos`
  - `dart test`
  - `dart pub publish --dry-run`
- [ ] Merge Release PR into `main`.
- [ ] Create annotated tag `vX.Y.Z` on `main` and push tag.
- [ ] Publish package to `pub.dev` (`dart pub publish`).
- [ ] Create GitHub Release from tag `vX.Y.Z` with changelog notes.
- [ ] Back-merge `main` into `dev` and delete `release/vX.Y.Z`.

### Phase 2: Starter Template (`khadem_template`)
- [ ] Update `khadem: ^X.Y.Z` constraint in `khadem_template/pubspec.yaml`.
- [ ] Update `README.md` version references if applicable.
- [ ] Verify clean template (`git status`, no `.env`, no logs/sqlite files).
- [ ] Run `dart pub get`, `dart analyze --fatal-infos`, and `dart test`.
- [ ] Test end-to-end project creation with `khadem new`.
- [ ] Tag `vX.Y.Z` on `khadem_template` `main` branch.

### Phase 3: Documentation (`khadem_docs`)
- [ ] Add/update release version in `config/versions.ts` (snapshot previous version under `pages/docs/vX.Y/` if minor/major).
- [ ] Update Migration Guide, Installation, and new feature docs.
- [ ] Run `npm run generate` and verify zero broken links/routes.
- [ ] Merge to `master` and verify GitHub Pages deployment.

### Phase 4: Community Launch
- [ ] Announce release on GitHub Discussions, Discord, and social channels with highlight summary and upgrade instructions.
