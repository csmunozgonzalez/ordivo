# Contributing to Ordivo

Thank you for considering contributing to **Ordivo**!

## Development Setup

1. Ensure you are on **macOS 14.0+** with Xcode Command Line Tools installed (`xcode-select --install`).
2. Fork and clone the repository:
   ```bash
   git clone https://github.com/csmunozgonzalez/ordivo.git
   cd ordivo
   ```
3. Build and run the generic open-source build:
   ```bash
   ./build.sh
   open Ordivo.app
   ```
4. Run the full isolated test suite before and after your changes:
   ```bash
   Tests/run.sh --generico
   ```
   Tests run with `-D ORDIVO_TESTS` in temporary directories with in-memory secrets — they never read or modify your real `~/Library/Application Support/Ordivo` data or macOS Keychain.

## Guidelines

- **Zero third-party Swift runtime dependencies:** Keep Ordivo lean and native using Apple system frameworks (`AppKit`, `SwiftUI`, `Vision`, `CoreML`, `PDFKit`, `CryptoKit`, `Security`, etc.).
- **Non-destructive by default:** File moves must verify integrity (`SHA-256`) and remain reversible; cleanup/discard actions must move items to macOS Trash (`trashItem`), never permanently delete user data.
- **No personal data or hardcoded paths:** Never commit `/Users/...` paths, personal categories, API keys, or private test fixtures. Run `python3 Tools/check_profile_leaks.py .` before pushing.
- **Add tests for behavior changes:** Add a `Tests/<Name>Workflow.swift` test (with `@main` and `precondition` checks) for any new workflow or bug fix.
- **Small, focused PRs:** Keep commits descriptive and scoped to a single feature or fix.

## License

By contributing to Ordivo, you agree that your contributions will be licensed under the **GNU General Public License v3.0** (see [LICENSE](LICENSE)).
