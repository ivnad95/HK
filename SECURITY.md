# Housekeeper Free security policy

**Report suspected vulnerabilities privately to [info@hubseo.dev](mailto:info@hubseo.dev?subject=Housekeeper%20Free%20security%20report)** with the subject **Housekeeper Free security report**. Keep sensitive details out of public issues, pull requests, commits and screenshots. If you are unsure whether a problem is security-sensitive, start with email.

## What to report

Examples include a scan unexpectedly changing files, an action reaching a protected location, an unexpected privileged operation, private data appearing in logs, a suspicious update or installer, or a credential committed to this repository.

If a file operation appears unsafe, stop using that action. Leave the Bin intact if you may need to recover files. Do not repeat an operation on personal data to produce a report.

## Versions and scope

This policy covers the Free app, its source, helper, build scripts and official distribution through this repository. The [latest published Free release](https://github.com/ivnad95/HK/releases/latest) and the current `main` branch are the reference versions for reviewing reports. Reports about older builds are welcome. There is no guaranteed backport schedule.

For a fork or local build, identify the revision and relevant differences if known. You do not need to reproduce a potentially harmful issue on another version. For a Pro or billing concern, use the same private email address and identify the product without sending a licence key or payment details.

## What to include

- The Housekeeper version and build or commit, where you obtained it, macOS version and processor family, if known.
- The affected feature, expected behaviour, what you observed and who or what may be affected.
- A minimal example using disposable files and invented paths, if you already have one. Mention relevant permission settings without sharing personal data.
- For an exposed credential, the repository path and commit or link where it appeared. **Never include the secret itself.** If you control the credential, revoke or rotate it promptly.

Remove account names, personal paths, file contents, tokens, signing material and identifiers from any evidence. Avoid sending complete logs or disk images. Start with a short description if more sensitive evidence would be needed.

## Review and disclosure

Maintainers assess the impact privately and may ask for clarification or a safe test case. Please coordinate public disclosure with the maintainers so affected users have an opportunity to update. When a fix is available, check the [release notes](https://github.com/ivnad95/HK/releases) and [security advisories](https://github.com/ivnad95/HK/security/advisories) for public guidance.

For an ordinary bug that can be described safely in public, [choose an issue form](https://github.com/ivnad95/HK/issues/new/choose).
