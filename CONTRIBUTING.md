# Co## 📋 Table of Contents

- [Code of Conduct](#code-of-conduct)
- [Security Policy](#security-policy)
- [Getting Started](#prerequisites)
- [Contribution Guidelines](#contribution-guidelines)
- [Submitting Changes](#submitting-changes)
- [License](#license)ing to Khadem

Thank you for your interest in contributing to **Khadem** – a powerful, modern Dart backend framework! We welcome contributions from developers of all skill levels and backgrounds.

## � Table of Contents

- [Code of Conduct](#code-of-conduct)
- [Getting Started](#prerequisites)
- [Contribution Guidelines](#contribution-guidelines)
- [Submitting Changes](#submitting-changes)
- [License](#license)

## 🤝 Code of Conduct

This project follows our [Code of Conduct](CODE_OF_CONDUCT.md). By participating, you agree to uphold this code and maintain a welcoming environment for all contributors.

## 🔐 Security Policy

If you discover a security vulnerability in Khadem, please **do not open a public issue**.  
Instead, report it privately via email: [khedrmahmoud.dev@gmail.com](mailto:khedrmahmoud.dev@gmail.com).  
We will work with you to resolve the issue quickly and responsibly.

### Security Best Practices
- **Responsible Disclosure**: Give us reasonable time to address vulnerabilities before public disclosure
- **Provide Details**: Include steps to reproduce, potential impact, and suggested fixes if possible
- **Stay Confidential**: Do not share vulnerability details publicly until we've issued a fix

## Prerequisites
- Dart SDK >= 3.0.0
- Git
- Advanced knowledge of Dart and backend development

## 📝 Contribution Guidelines

### ✅ We Welcome

- **Bug fixes** - Fix issues and improve stability
- **New features** - Add functionality (discuss in issues first)
- **Performance improvements** - Optimize code and reduce resource usage
- **Documentation** - Improve docs, guides, and examples
- **Tests** - Add or improve test coverage
- **Code quality** - Refactoring, linting, and style improvements
- **Examples** - Add usage examples and tutorials

### Code Standards

#### Dart Code Style
- Follow the [Dart style guide](https://dart.dev/guides/language/effective-dart/style)
- Use `dart format` to format your code
- Ensure `dart analyze` passes without warnings
- Write clear, readable, and well-documented code

#### Commit Messages
Use clear, descriptive commit messages:
```
feat: add JWT authentication middleware
fix: resolve memory leak in cache provider
docs: update CLI usage examples
```

#### Testing
- Write unit tests for new features
- Ensure all tests pass before submitting
- Aim for good test coverage
- Test edge cases and error conditions

#### Documentation
- Update documentation for API changes
- Add code comments for complex logic
- Update examples and guides as needed

## 🔄 Submitting Changes

For detailed branching rules, commit standards, and branch cleanup commands, see our [Git Workflow Guide](GIT_WORKFLOW.md).

### 1. Choose or Create an Issue
- Check [existing issues](https://github.com/khedrmahmoud/khadem/issues) for your idea
- Create a new issue if none exists
- Discuss major changes before implementing

### 2. Create a Branch
Always branch off the latest `dev`:
```bash
git checkout dev
git pull --rebase origin dev
git checkout -b feature/your-feature-name
# or
git checkout -b fix/issue-number-description
```

### 3. Make Your Changes
- Write clean, tested code
- Follow Conventional Commits (e.g. `feat(http): ...`, `fix(query): ...`)
- Keep changes focused and atomic

### 4. Test Your Changes Locally
```bash
# Format code
dart format .

# Run static analysis
dart analyze --fatal-infos

# Run tests
dart test
```

### 5. Submit a Pull Request
- Push your branch to your fork / origin
- Create a Pull Request against the **`dev`** branch (production releases are cut from `dev` to `main`)
- Fill out the PR template completely
- Link to any related issues
- Request review from maintainers

### 6. Address Feedback
- Be responsive to reviewer comments
- Make requested changes
- Keep the conversation professional and constructive

## 📄 License

By contributing to Khadem, you agree that your contributions will be licensed under the [Apache License 2.0](LICENSE.md), the same license that covers the project.

## 🙏 Recognition

Contributors are recognized in our release notes and contributor acknowledgments. We appreciate all contributions, big and small!

---

**Thank you for contributing to Khadem!** 🎉

Your efforts help make this framework better for the entire Dart community.

 
