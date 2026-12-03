# Contributing to Khadem

Thank you for your interest in contributing to **Khadem** — a modern, secure Dart backend framework.

All contributions must follow our project standards so the codebase remains consistent, reliable, and production-grade.

---

## 📋 Governance & Standards Documents

Before writing code or opening a pull request, please read:

- **[Git Workflow & Branching Strategy](GIT_WORKFLOW.md)** — Branches, naming, Conventional Commits, and PR flow
- **[Engineering & Coding Standards](CODING_STANDARDS.md)** — Architecture rules, Dart style, security invariants, and testing
- **[Release & Launch Policy](RELEASE_AND_LAUNCH.md)** — Semantic Versioning, tagging, and release checklists
- **[Security Policy](SECURITY.md)** — Supported versions and private vulnerability reporting
- **[Code of Conduct](CODE_OF_CONDUCT.md)** — Community expectations

---

## 🛠️ Prerequisites

- **Dart SDK**: `>= 3.8.0 < 4.0.0`
- **Git**: Latest stable version

---

## 🔄 Quick Contribution Flow

1. **Discuss First**: Check [existing issues](https://github.com/khedrmahmoud/khadem/issues) or open one before starting major features.
2. **Branch from `dev`**:
   ```bash
   git checkout dev
   git pull --rebase origin dev
   git checkout -b feature/your-feature-name
   ```
3. **Implement & Test**:
   - Follow [CODING_STANDARDS.md](CODING_STANDARDS.md).
   - Use [Conventional Commits](https://www.conventionalcommits.org/) (e.g., `feat(auth): add token revocation`).
   - Run all mandatory local checks:
     ```bash
     dart format --output=none --set-exit-if-changed .
     dart analyze --fatal-infos
     dart test
     ```
4. **Open a Pull Request**:
   - Target **`dev`** (never `main`, except for release/hotfix PRs).
   - Complete the PR template and link the related issue (`Closes #123`).

---

## 📄 License

By contributing to Khadem, you agree that your contributions will be licensed under the [Apache License 2.0](LICENSE).
