<div align="center">
  <img src="docs/assets/social-preview.png" alt="Ordivo — Local-First Native macOS File Organizer with On-Device ML, Core ML Face Recognition & MCP" width="100%" />

  <br/>
  <br/>

  <p>
    <strong>🇺🇸 English</strong>
    ·
    <a href="docs/README.es.md">🇪🇸 Español</a>
  </p>

  <p>
    <a href="https://github.com/csmunozgonzalez/ordivo/actions/workflows/build.yml">
      <img src="https://github.com/csmunozgonzalez/ordivo/actions/workflows/build.yml/badge.svg" alt="macOS Build & Tests" />
    </a>
    <a href="https://github.com/csmunozgonzalez/ordivo/releases/latest">
      <img src="https://img.shields.io/github/v/release/csmunozgonzalez/ordivo?color=22D3EE&label=Release" alt="Latest Release" />
    </a>
    <a href="https://github.com/csmunozgonzalez/ordivo/stargazers">
      <img src="https://img.shields.io/github/stars/csmunozgonzalez/ordivo?style=flat&color=FFB340" alt="GitHub Stars" />
    </a>
    <a href="LICENSE">
      <img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPL v3" />
    </a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-5%2B%20%7C%20Core%20ML-FA7343?logo=swift&logoColor=white" alt="Swift & Core ML" />
  </p>

  <p>
    <a href="https://github.com/csmunozgonzalez/ordivo/releases/latest"><strong>⬇ Download v1.0.0</strong></a>
    ·
    <a href="#demo">Demo</a>
    ·
    <a href="#features">Features</a>
    ·
    <a href="#the-six-sections">Interface</a>
    ·
    <a href="#requirements--installation">Installation</a>
    ·
    <a href="#build-from-source">Build from Source</a>
    ·
    <a href="docs/ARCHITECTURE.md">Architecture</a>
  </p>
</div>

---

**Ordivo** is a **100% native macOS** file organizer built with **SwiftUI, AppKit, Apple Vision, and Core ML** that classifies, renames, deduplicates, searches, and backs up your files locally — with **zero Electron, zero subscription, zero telemetry, and 0-token on-device ML** (plus optional Ollama / Gemini AI reinforcement and a built-in **MCP server**).

## Demo

https://github.com/user-attachments/assets/4d8e1740-8e18-4941-b07e-338adf71e9ef

## Why Ordivo?

Most file organizers either rely on brittle regex rules or upload your private documents and family photos to cloud AI servers. Ordivo flips that model: an on-device hybrid engine reads PDFs, Office documents, Excel sheets, EXIF metadata, scanned pages (Apple Vision OCR), and faces (**SFace Core ML**) directly on your Mac. Every move is SHA-256 verified, non-destructive, and 100% reversible from History.

## The Six Sections

Each section (`⌘1` … `⌘6`, `⌘,` for Settings) has its own lighting theme and a single primary action:

- **Home (`⌘1`)** — An interactive 3D glass folder (`FolderScene`) surrounded by your real files. Click **Organize** to preview every destination; confirm and watch files glide into the folder in sync with real disk moves. **Undo** brings them right back. Respects macOS *Reduce Motion*.
- **Organize (`⌘2`)** — Full batch workspace with live Quick Look preview, multi-folder scanning (Downloads, Documents, Desktop, iCloud, Google Drive, or any custom folder), **Smart Deep Scan** (keeps `.git` and code repos intact as atomic units), **One-by-One** triage for ambiguous files, and a dedicated **To Discard** view for temporary and redundant clutter.
- **Search (`⌘3` / `⌘F`)** — Instant search across everything you have organized by filename, folder, person, document type, or year — plus optional full-text search via macOS Spotlight without ever triggering cloud downloads.
- **People (`⌘4`)** — On-device face recognition powered by **SFace (Core ML)** with 5-point facial alignment. Label reference photos locally, assign a target folder per person, correct mistakes with negative learning, and auto-route photos by who appears in them.
- **Space (`⌘5`)** — Safe cache cleaner (Xcode `DerivedData`, `pnpm-store`, `npm`, `pip`, `uv`, Homebrew) and exact **SHA-256 duplicate unifier** that never touches `.git` repositories or secrets.
- **History (`⌘6`)** — Grouped by day with full SHA-256 verification records and 1-click **Undo** (restoring original paths and filenames).

## Features

| Area | Highlights |
|---|---|
| **Hybrid Local ML + Optional AI** | Incremental Naive Bayes + TF-IDF cosine engine (0 tokens) that learns from every correction. Optional **Ollama Local**, **Ollama Cloud**, or **Google Gemini** fallback only for low-confidence files, with automatic distillation back into local ML. |
| **Deep Document & OCR Intelligence** | Extracts text from PDFs (`PDFKit`), automatically falls back to **Apple Vision OCR** on scanned PDFs/images, reads `.docx`/`.pptx`/`.xlsx`/`.odt`/`.rtf` (including Excel worksheet tab names), and detects 13 structured document types (IDs, receipts, invoices, bank statements, tax filings, contracts, diplomas, medical records, templates). |
| **On-Device Face Recognition (SFace)** | 5-point Vision landmark alignment (`112×112`) + **Core ML SFace** (`128-dim` unit embeddings, Apache-2.0). Recognizes people, group photos, and visual scenes (travel/EXIF GPS, dining, portraits, pets) 100% offline. |
| **Smart Renaming & Voice Dictation (`🎙`)** | Turns cryptic names (`IMG_4821.jpg`, `2026-08-03_014.pdf`, hashes) into clean `YYYY-MM-DD_Description.ext` names while strictly protecting code repos and config files. Local `SFSpeechRecognizer` lets you dictate what a file is in one click. |
| **Non-Destructive Temporaries & Discard** | Mark downloads as temporary (`1`, `7`, or `30` days); auto-trashes when due only if unmodified. Safely flags already-installed `.dmg`/`.pkg` installers, already-extracted `.zip` archives, SHA-256 duplicates, and `~$` Office lock files. Never empties the macOS Trash. |
| **External Drive + Batched 3-2-1 Cloud Backup** | Moves files to an external SSD (with offline staging queue when disconnected) and backs up incrementally to **iCloud Drive**, **Google Drive**, or **Google Cloud Storage** (`rclone`/`gcloud`) in space-safe batches that keep 5 GB free on your Mac and evict uploaded cloud copies automatically. |
| **Lightweight Git Repo Cloud Mirror** | Excludes heavy Git repositories with remotes from cloud sync and replaces them in the cloud with a lightweight `REPO_EN_GIT.md` manifest (`remote`, branch, commit, `git clone` command), saving gigabytes of cloud quota. |
| **Native Swift MCP Server (`Ordivo --mcp`)** | Built-in JSON-RPC 2.0 `stdio` Model Context Protocol server exposing 12 `ordivo_*` tools (with read-only mode and live UI reload) for Claude Desktop, Cursor, Antigravity, and other MCP clients. |
| **Privacy & Security by Design** | Zero telemetry. API keys are stored exclusively in the **macOS Keychain** (`SecretStore.swift`), never in `brain.json`. Personal rules live in a gitignored `Profiles/Personal.swift` verified by an automated leak checker. |
| **Bilingual Native UI (EN / ES)** | Automatically follows your macOS system language (`Auto (macOS)`) with an instant live `🌐 EN / ES` switcher in the sidebar, First Launch screen, and Settings — updating views, menus, dates, and voice recognition locale with zero restart. |

## Requirements & Installation

- **macOS 14.0 (Sonoma) or later**
- **Apple Silicon (`arm64`) & Intel (`x86_64`)** — Universal macOS binary

### Install from GitHub Releases

1. Download **`Ordivo-v1.0.0-macos-universal.zip`** from the [Latest Release](https://github.com/csmunozgonzalez/ordivo/releases/latest).
2. Verify the SHA-256 checksum listed in the release notes:
   ```bash
   shasum -a 256 Ordivo-v1.0.0-macos-universal.zip
   ```
3. Unzip and drag **`Ordivo.app`** into `/Applications`.
4. **First launch (unsigned/ad-hoc open-source build):** Right-click `Ordivo.app` → **Open** (or allow it once under *System Settings → Privacy & Security*). On macOS 15 (Sequoia) or newer, if macOS still blocks the ad-hoc bundle, clear the download quarantine attribute once:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Ordivo.app
   ```

> **Permissions transparency:** Ordivo only asks for folder access you select, plus optional **Microphone & Speech Recognition** if you use the `🎙` voice button. See [SECURITY.md](SECURITY.md) for the full breakdown.

## Build from Source

Requires macOS 14+ and **Xcode 15+** (needed for SwiftUI `@Observable` macros; no CocoaPods, no SPM fetch, no Electron).

```bash
git clone https://github.com/csmunozgonzalez/ordivo.git
cd ordivo
./build.sh
open Ordivo.app
```

### Personal Profile vs. Shareable Build

All personal categories, projects, and voice vocabulary live in an optional, gitignored `Profiles/Personal.swift`. The repository ships with the clean neutral [Profiles/Generic.swift](Profiles/Generic.swift):

```bash
# Build using Profiles/Personal.swift if present (or Generic.swift otherwise)
./build.sh

# Build clean shareable Universal dist/Ordivo.app (arm64 + x86_64) and verify zero personal data leaks
./build.sh --compartir --universal

# Run all isolated automated tests (never touches real brain.json, faces, or Keychain)
Tests/run.sh --generico
```

## Native MCP Server

Connect Ordivo directly to Claude Desktop, Cursor, or any MCP client via `Settings → Intelligence` (1-click registration with automatic config backup) or manually:

```json
{
  "mcpServers": {
    "ordivo": {
      "command": "/Applications/Ordivo.app/Contents/MacOS/Ordivo",
      "args": ["--mcp"]
    }
  }
}
```

## Repository Layout

```text
ordivo/
├── Sources/                 # 42 modular Swift files (AppKit, SwiftUI, Vision, Core ML, MCP, L10n)
├── Profiles/                # Generic.swift (committed) + optional Personal.swift (gitignored)
├── Assets/                  # Master app icon (AppIconRaw.png) + Core ML SFace model (Apache-2.0)
├── Tests/                   # 17 isolated end-to-end Swift workflow tests + run.sh
├── Tools/                   # Profile leak checker, SFace converter & optional offline audio helpers
├── docs/                    # Architecture guide, Spanish README, and visual assets
├── .github/                 # CI build & test workflow + Issue/PR templates
├── build.sh                 # Zero-dependency native macOS .app builder
├── CHANGELOG.md
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE                  # GNU General Public License v3.0
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for a detailed module map and data-flow overview.

## Contributing & License

Contributions, bug reports, and feature ideas are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) before opening a PR.

If Ordivo helps keep your Mac clean and private, consider giving it a ⭐ on GitHub!

- **Ordivo source code:** [GNU General Public License v3.0](LICENSE) — Copyright © 2026 Cristian Muñoz (`csmunozgonzalez`).
- **Bundled SFace face recognition model:** [Apache License 2.0](Assets/FaceModel/LICENSE-SFace.txt) (OpenCV Zoo).
