# Contributing to Housekeeper Free

You can fork Housekeeper Free, make non-commercial improvements and open a pull request. Forks and pull requests must stay non-commercial: mark unofficial builds as unofficial and never present a fork as an official Housekeeper release. The [licence](LICENSE) covers what you may share and how HubSEO may use a contribution, including in Housekeeper Pro. You retain copyright in your work.

Please read the [code of conduct](CODE_OF_CONDUCT.md). To report a public problem or suggest an improvement, [choose an issue form](https://github.com/ivnad95/HK/issues/new/choose). Use invented paths and remove personal information from examples.

1. Fork the Free repository and create a branch for one change.
2. Describe the behaviour you want to improve. For a bug, give the macOS version, whether you use Intel or Apple silicon, and the steps that reproduce it.
3. For Swift changes, run `swift build` and `swift test --no-parallel` from the repository root. For interface changes, run the relevant [accessibility checks](ACCESSIBILITY.md#accessibility-checks-for-contributors) and describe the results. Include a redacted screenshot with a text description where useful.
4. Open a pull request with a summary of the change, the checks you ran and the machines you tested on. Identify any third-party material and its licence. Submit original changes only when you have authority to grant the rights described in the licence, including any necessary employer permission.

For a security issue or accidentally exposed credential, follow the [security policy](SECURITY.md) and contact info@hubseo.dev privately. Never include the credential itself.

For commercial licensing, contact info@hubseo.dev.

## Safe development and review

- For questions about using the app, [start here](SUPPORT.md). For a public change, search existing issues first and link the relevant one if available.
- Use disposable test files. Keep scans read-only. Preserve path validation, review, confirmation and recovery. Never test removals on personal files. The Trash service tests can briefly put fixture items in your Mac’s Bin before restoring them. Leave the Bin intact during tests.
- For file-handling changes, include tests for permission failures, symlink escapes, protected locations, changed files and recovery where relevant. Describe any behaviour that could affect user data.
- Review staged changes with `git diff --cached`. Keep signing files, credentials, personal diagnostics and private Pro sources out of commits. If a credential was exposed, follow the [security policy](SECURITY.md).
- Pull requests do not need signing credentials. Never send a maintainer secrets to make a check pass. Changes to dependencies, packaging and workflows should explain the permissions they need. Keep external actions pinned to reviewed full commit IDs.
- Contributions remain yours. Under the [contribution terms](LICENSE), HubSEO can also use and sublicense submitted work commercially in Free and Pro. Check those terms before opening a pull request.
