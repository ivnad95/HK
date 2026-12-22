# Contributing to Housekeeper Free

You can fork Housekeeper Free, make non-commercial improvements and open a pull request. Forks and pull requests must stay non-commercial: mark unofficial builds as unofficial and never present a fork as an official Housekeeper release. The [licence](LICENSE) covers what you may share and how HubSEO may use a contribution, including in Housekeeper Pro. You retain copyright in your work.

Please read the [code of conduct](CODE_OF_CONDUCT.md). To report a public problem or suggest an improvement, [choose an issue form](https://github.com/ivnad95/HK/issues/new/choose). Use invented paths and remove personal information from examples.

1. Fork the Free repository and create a branch for one change.
2. Describe the behaviour you want to improve. For a bug, give the macOS version, whether you use Intel or Apple silicon, and the steps that reproduce it.
3. For Swift changes, run `swift build` and `swift test --no-parallel` from the repository root. For interface changes, run the relevant [accessibility checks](ACCESSIBILITY.md#accessibility-checks-for-contributors) and describe the results. Include a redacted screenshot with a text description where useful.
4. Open a pull request with a summary of the change, the checks you ran and the machines you tested on. Identify any third-party material and its licence. Submit original changes only when you have authority to grant the rights described in the licence, including any necessary employer permission.

For a security issue or accidentally exposed credential, follow the [security policy](SECURITY.md) and contact info@hubseo.dev privately. Never include the credential itself.

For commercial licensing, contact info@hubseo.dev.
