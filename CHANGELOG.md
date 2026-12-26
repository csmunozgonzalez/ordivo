# Changelog

All notable changes to **Ordivo** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.1] - 2026-12-26

### Fixed
- **Dictation is now strictly on-device:** version 1.0.0 could fall back to Apple's speech servers on Macs without offline support for the language. Ordivo now requires on-device recognition and explains how to add the language when it is missing.
- **No cloud contact at launch:** version 1.0.0 asked `ollama.com` for its model list every time it opened, with the saved Ollama key if there was one, even when another AI was chosen. Ollama Cloud is now contacted only when you choose it.
- **Fewer permission prompts:** a saved API key is read from the Keychain only when the chosen AI needs it.
- **MCP server version** now always matches the app version.
- Renamed an internal document type to a neutral name.

### Added
- **Update notice:** a daily check of the public GitHub release page, with *Check for Updates…* and an on/off option in the Ordivo menu. Nothing is downloaded or installed automatically.
- The GNU GPLv3 text is now included inside `Ordivo.app`.
- `UpdateCheckerWorkflow` test.

## [1.0.0] - 2026-12-20

### Added
- **6-section native macOS interface** (`Home`, `Organize`, `Search`, `People`, `Space`, `History`, plus `Settings`) with section-specific lighting themes, full `Edit` menu shortcuts (`⌘C/⌘V/⌘X/⌘A/⌘Z`), and a 3D animated glass folder on Home respecting *Reduce Motion*.
- **Hybrid Local ML + Optional AI Engine:** 0-token incremental Naive Bayes + TF-IDF cosine classifier with explicit rules, parent-folder conflict detection, and optional Ollama Local, Ollama Cloud, or Google Gemini fallback with automatic distillation.
- **Deep Document & OCR Pipeline:** Native `PDFKit` extraction, automatic Apple Vision OCR fallback on scanned PDFs/images, Office XML extraction (`.docx`, `.pptx`, `.xlsx` including sheet tab names, `.odt`, `.rtf`), and recognition of 13 structured document types.
- **On-Device Face Recognition (Core ML SFace):** 5-point Vision facial alignment (`112×112`) + bundled SFace Core ML model (`128-dim` normalized embeddings), interactive face tagging/correction with negative learning, and EXIF/scene photo routing.
- **Instant Global Search (`⌘F`):** Searches organized files by name, folder, person, type, year, and optional Spotlight text without downloading cloud placeholders.
- **Non-Destructive Temporaries & Discard View:** 1/7/30-day expiration marks with signature verification, safe cleanup suggestions (installed `.dmg`/`.pkg`, extracted `.zip`, SHA-256 copies, `~$` lock files), and macOS Trash-only deletion with Undo.
- **Space-Safe Batched 3-2-1 Cloud Backup:** Incremental backup to iCloud Drive, Google Drive, and Google Cloud Storage (`rclone`/`gcloud`) that keeps 5 GB free on the Mac, evicts uploaded local copies, and generates lightweight `REPO_EN_GIT.md` mirrors for excluded Git repositories.
- **Native Swift MCP Server (`Ordivo --mcp`):** JSON-RPC 2.0 `stdio` server exposing 12 `ordivo_*` tools with read-only mode and live UI reload.
- **macOS Keychain Secret Storage:** Keeps Ollama and Gemini API keys in Keychain (`SecretStore.swift`) outside `brain.json`.
- **Personal vs. Shareable Profile System:** Clean separation between `Profiles/Generic.swift` and gitignored `Profiles/Personal.swift`, enforced by `Tools/check_profile_leaks.py` and `./build.sh --compartir`.
- **Bilingual Native UI (English & Spanish):** Automatic macOS system language detection (`Auto (macOS)`) plus instant live `🌐 EN / ES` switching across all 6 sections, Settings, First Launch, Menu Bar, floating download card, date formats, and voice recognition locale (`Localization.swift`).
- **Universal macOS Binary (`arm64` + `x86_64`):** Added `./build.sh --universal` compiling both `Ordivo` and `Helpers/VoiceEngine` for Apple Silicon and Intel Macs, verified automatically in GitHub Actions CI.
- **Isolated Automated Workflow Test Suite (`Tests/run.sh`):** 17 end-to-end Swift workflow tests (including `LocalizationWorkflow`) running in ephemeral directories with in-memory secret stores.
