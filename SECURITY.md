# Security Policy

Security is a core priority for **Khadem**. We take all vulnerability reports seriously and appreciate responsible disclosure from the community.

---

## Supported Versions

Only the latest minor release receives active security patches. Critical vulnerabilities may be backported to the previous minor release at the maintainers' discretion.

| Version | Supported | Notes |
| :--- | :---: | :--- |
| `2.1.x` | ✅ Yes | Active security & bug fix support |
| `2.0.x` | ⚠️ Critical only | Upgrade to `2.1.x` recommended |
| `< 2.0.0` | ❌ No | End of life; no longer maintained |

---

## Reporting a Vulnerability

**Please do NOT open a public GitHub issue for security vulnerabilities.**

Instead, report vulnerabilities privately through one of the following channels:

1. **GitHub Security Advisories** (Preferred): Use the *Report a vulnerability* button in the repository's **Security** tab.
2. **Email**: Send an encrypted or detailed report to **[khedrmahmoud.dev@gmail.com](mailto:khedrmahmoud.dev@gmail.com)** with the subject `[SECURITY] Khadem - <short summary>`.

### What to Include
- Affected Khadem version(s) and Dart SDK version
- Component/module affected (e.g., Router, ORM, Auth, Storage)
- Step-by-step reproduction instructions or a minimal Proof of Concept (PoC)
- Potential impact and suggested remediation (if known)

---

## Disclosure & Response SLA

- **Acknowledgment**: Within **48 hours** of report receipt.
- **Triage & Assessment**: Within **7 days** (severity classification and reproduction confirmation).
- **Remediation**: Critical/High issues are prioritized for an immediate `hotfix/vX.Y.Z` release.
- **Coordinated Disclosure**: We will coordinate public advisory publication (and CVE assignment, if applicable) once a patched release is available on `pub.dev`.
