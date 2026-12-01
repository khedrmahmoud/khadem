# Khadem Git Workflow & Branching Strategy

A comprehensive guide for development, branching, committing, testing, and branch cleanup for the Khadem framework repository.

---

## 🏛️ Branch Architecture

Khadem follows an enhanced Gitflow model optimized for open-source Dart libraries:

```text
main (v2.1.0) ──────────────────────────●─────── (Production / Pub.dev releases)
                                        ▲
                                        │ (Release PR)
dev ──────●───────●─────────●───────────●─────── (Primary integration branch)
          │       ▲         ▲
          │       │         │ (Feature/Fix PR)
          └───► feature/* ──┘
          └───► fix/*
          └───► security/*
```

### Primary Branches

| Branch | Purpose | Protected | Pull Request Target |
| :--- | :--- | :---: | :--- |
| `main` | Production releases, pub.dev releases, version tags (`vX.Y.Z`). | **Yes** | Releases (`release/*`) and hotfixes (`hotfix/*`) only. |
| `dev` | Active development, feature integration, CI testing. | **Yes** | Topic branches (`feature/*`, `fix/*`, etc.) and back-merges from `main`. |
| `release/vX.Y.Z` | Release stabilization & QA freeze (no new features). | **Yes** | Bug/doc fixes during release prep. |
| `hotfix/vX.Y.Z` | Urgent production/security patches branched off `main`. | **Yes** | Critical fixes only; must back-merge to `dev`. |

---

## 🌿 Branch Naming Conventions

All topic branches must use lowercase kebab-case (`^[a-z0-9-]+$`) and branch off the latest `dev` (except `hotfix/*`, which branches off `main`):

| Prefix | Usage | Base Branch | Example |
| :--- | :--- | :--- | :--- |
| `feature/` | New functionality or API additions | `dev` | `feature/websocket-broadcast` |
| `fix/` | Bug fixes or issue resolutions | `dev` | `fix/query-builder-bindings` |
| `security/` | Security patches & vulnerability hardening | `dev` / `main` | `security/mime-type-sniffing` |
| `perf/` | Performance optimizations | `dev` | `perf/route-lookup-cache` |
| `refactor/` | Code structure improvements without API change | `dev` | `refactor/http-pipeline` |
| `docs/` | Documentation improvements | `dev` | `docs/validation-guide` |
| `test/` | Test suite additions or improvements | `dev` | `test/orm-eager-loading` |
| `chore/` | Maintenance, dependencies, tooling | `dev` | `chore/update-lints` |
| `release/` | Release stabilization & version bump | `dev` | `release/v2.2.0` |
| `hotfix/` | Urgent production patch | `main` | `hotfix/v2.1.1` |

---

## 📋 Step-by-Step Developer Workflow

### Step 1: Synchronize Base Branch (`dev`)

Always start from the latest commit on `dev`:

```bash
# 1. Switch to dev
git checkout dev

# 2. Fetch and pull latest changes with prune
git fetch --prune origin
git pull --rebase origin dev
```

---

### Step 2: Create a Feature / Fix Branch

```bash
# Example: Creating a new feature branch
git checkout -b feature/jwt-refresh-tokens

# Example: Creating a bugfix branch
git checkout -b fix/issue-42-route-binding
```

---

### Step 3: Make Changes & Follow Conventional Commits

Commit messages should adhere to the [Conventional Commits](https://www.conventionalcommits.org/) specification:

**Format:**
```text
<type>(<scope>): <short imperative description>

[optional body explaining motivation and context]

[optional footer(s), e.g. Closes #123]
```

**Allowed Types:**
- `feat`: A new feature
- `fix`: A bug fix
- `security`: Security remediation
- `refactor`: Code change that neither fixes a bug nor adds a feature
- `perf`: Performance improvement
- `docs`: Documentation only changes
- `test`: Adding or correcting tests
- `chore`: Tooling, configs, or release prep

**Examples:**
```bash
git commit -m "feat(auth): add refresh token rotation support"
git commit -m "fix(database): cast DateTime values correctly in query_builder"
git commit -m "security(http): sanitize uploaded filenames against path traversal"
git commit -m "docs(example): simplify example to single main.dart entrypoint"
```

---

### Step 4: Run Pre-Push Quality Verification

Before pushing your branch, execute the mandatory verification steps locally:

```bash
# 1. Format all code
dart format .

# 2. Run static analysis (must report zero warnings/errors)
dart analyze --fatal-infos

# 3. Execute test suite
dart test
```

> 💡 **Tip:** If any formatting or lints fail, resolve them before opening a PR.

---

### Step 5: Push Branch & Open Pull Request

```bash
# Push branch to origin
git push -u origin feature/your-branch-name
```

1. Navigate to [GitHub Repository](https://github.com/khedrmahmoud/khadem).
2. Open a Pull Request targeting **`dev`** (not `main`).
3. Fill out the PR template describing the changes, tests added, and linked issues.
4. Ensure CI tests and analysis pass on GitHub Actions.

---

### Step 6: Post-Merge Branch Cleanup (Local & Remote)

Once your PR is reviewed and merged into `dev` on GitHub:

#### 1. Prune Remote Tracking Branches
```bash
git fetch --prune origin
```

#### 2. Safely Delete Merged Local Branches
Delete branches that have been merged into `dev`:
```bash
# Switch to dev and update
git checkout dev
git pull --rebase origin dev

# Safely delete local merged branches
# (Git's -d flag ensures only fully merged branches are removed)
git branch -d feature/your-branch-name
```

#### 3. Delete Stale Remote Branches (if not auto-deleted by GitHub)
```bash
git push origin --delete feature/your-branch-name
```

#### 4. Batch Delete All Merged Local Branches (PowerShell)
To clean up all local branches that are already merged into `dev`:
```powershell
git checkout dev
git branch --merged dev | Where-Object { $_ -notmatch '^\*' -and $_ -notmatch 'dev' -and $_ -notmatch 'main' } | ForEach-Object { git branch -d $_.Trim() }
```

---

## 🚀 Release Process (Maintainers Only)

When releasing a new version to pub.dev:

1. **Cut Release Branch from `dev`:**
   ```bash
   git checkout dev
   git pull --rebase origin dev
   git checkout -b chore/release-v2.2.0
   ```
2. **Update Versions:**
   - Update `version` in `pubspec.yaml`.
   - Update `CHANGELOG.md` with release notes and date.
3. **Verify:**
   ```bash
   dart analyze --fatal-infos
   dart test
   dart pub publish --dry-run
   ```
4. **Merge to `main` and Tag:**
   - Open PR from `chore/release-v2.2.0` into `main`.
   - After merge, tag the release:
     ```bash
     git checkout main
     git pull origin main
     git tag -a v2.2.0 -m "Release v2.2.0"
     git push origin v2.2.0
     ```
5. **Sync Back to `dev`:**
   ```bash
   git checkout dev
   git merge main
   git push origin dev
   ```

---

## ⚡ Quick Command Reference

| Action | Command |
| :--- | :--- |
| **Sync `dev`** | `git checkout dev && git pull --rebase origin dev` |
| **New branch** | `git checkout -b <type>/<description>` |
| **Run QA** | `dart format . && dart analyze --fatal-infos && dart test` |
| **Push branch** | `git push -u origin <branch-name>` |
| **Prune remotes** | `git fetch --prune origin` |
| **Delete local branch** | `git branch -d <branch-name>` |
| **Delete remote branch** | `git push origin --delete <branch-name>` |
| **List merged branches** | `git branch --merged dev` |
