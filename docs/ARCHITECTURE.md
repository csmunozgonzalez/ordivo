# Ordivo Architecture

Ordivo is a zero-dependency native macOS application compiled directly with `swiftc` against Apple system frameworks (`AppKit`, `SwiftUI`, `Vision`, `CoreML`, `PDFKit`, `ImageIO`, `QuickLookThumbnailing`, `Speech`, `AVFoundation`, `Security`, `CryptoKit`).

## High-Level Data Flow

```text
Downloads / Custom Folder / Cloud Drive
                │
                ▼
     ┌─────────────────────┐
     │  FeatureExtractor   │  PDFKit + Vision OCR + Office XML + EXIF + SFace Core ML
     └──────────┬──────────┘
                ▼
     ┌─────────────────────┐
     │  HybridClassifier   │  Explicit Rules -> Face Profiles -> Local NB/TF-IDF -> Optional AI (Ollama/Gemini)
     └──────────┬──────────┘
                │
       ┌────────┴────────┐
       ▼                 ▼
  SmartRenamer     Conflict & Discard Guards
       │                 │
       └────────┬────────┘
                ▼
     ┌─────────────────────┐
     │ FileOrganizerService│  SHA-256 copy + verify + deduplicate + Trash/Undo log
     └──────────┬──────────┘
                ▼
     ┌─────────────────────┐
     │     CloudBackup     │  Batched 3-2-1 backup (keeps 5 GB free, evicts uploaded files)
     └─────────────────────┘
```

## Module Map (`Sources/`)

### 1. Core Classification & Extraction
- **`FeatureExtractor.swift`**: Extracts filename tokens, meaningful parent folder context, download origin domain (`kMDItemWhereFroms`), code repository markers, PDF text (`PDFKit`), automatic Apple Vision OCR fallback for scanned PDFs/images, OpenXML/ODF text (`.docx`, `.pptx`, `.xlsx` including worksheet names, `.odt`, `.rtf`), EXIF camera/GPS flags, and 13 structured document types.
- **`DocumentAnalysis.swift`**: Fingerprinting and deep document structure helpers.
- **`HybridClassifier.swift`**: Combines explicit user rules, person profile routing, entity/folder priors with conflict detection (*possible misplaced file*), incremental Multinomial Naive Bayes + TF-IDF cosine similarity, and optional hybrid AI calls (Ollama local, Ollama Cloud, or Gemini API) with JSON parsing and distillation back into local samples.
- **`SmartRenamer.swift`**: Generates clean `YYYY-MM-DD_Description.ext` filenames from document types, OCR/content tokens, recognized people, and photo scenes while protecting code repositories, configs, and installers.
- **`VoiceClassifier.swift`**: Local `SFSpeechRecognizer` dictation with project vocabulary hints and phonetic correction. Requests are on-device only.
- **`UpdateChecker.swift`**: Daily, optional check of the public GitHub release page. It shows a notice and never downloads or installs.

### 2. On-Device Face Recognition (Core ML)
- **`FaceEmbedder.swift`**: Detects faces via Apple Vision, extracts 5 facial landmarks (eyes, nose, mouth corners), applies an affine alignment transform to the `112×112` ArcFace/SFace template, and runs the bundled **`SFace.mlmodelc`** (Apache-2.0) Core ML model to produce a normalized 128-float unit embedding (`SFC1`).
- **`FaceRecognitionService.swift`**: Manages `PersonProfile` records in `faces.json`, multi-sample cosine distance matching, negative rejection samples (when a user corrects a false match), and tie-avoidance margins.

### 3. Safe File Operations, Search, Discard & Cloud Backup
- **`FileOrganizerService.swift`**: Atomic cross-volume transfers with SHA-256 verification, optional exact-content deduplication, offline external-drive staging queue, and 100% reversible undo records.
- **`CloudBackup.swift`**: Space-aware incremental cloud backup engine (`BackupPlace`) that preserves at least 5 GB free on the Mac internal SSD, monitors cloud upload completion, evicts uploaded local copies (`evictUbiquitousItem`), respects exclusions and lightweight Git repo manifests (`REPO_EN_GIT.md`), and halts cleanly on quota/stall conditions.
- **`Discard.swift`**: Non-destructive temporary file scheduler (`1`/`7`/`30` days with modification signature verification) and safe discard suggestions (already-installed `.dmg`/`.pkg`, extracted `.zip`, SHA-256 copies, Office `~$` locks, and learned discard habits). All deletions use macOS Trash exclusively.
- **`FileSearch.swift`**: Background filesystem indexer over the organized archive (reading metadata without triggering cloud downloads), diacritic-insensitive tokenized search, atomic code-repo collapsing, and optional Spotlight content queries.
- **`CacheCleanerService.swift`** & **`Cleanup.swift`**: Safe developer cache scanner (green regenerable vs. amber review tiers, hardcoded `.git`/`.env` protection) and exact SHA-256 duplicate finder.
- **`FolderAuditorService.swift`**: Coherence auditor that evaluates already-organized folders without parent-folder bias.
- **`DownloadsWatcher.swift`**: Per-source `DispatchSource` filesystem watcher ignoring in-progress browser downloads (`.crdownload`, `.part`, `.download`).

### 4. Native MCP Server & Security
- **`MCPServer.swift`**: Headless JSON-RPC 2.0 `stdio` server invoked via `Ordivo --mcp`, exposing 12 `ordivo_*` tools with optional read-only mode and live GUI refresh over `DistributedNotificationCenter`.
- **`SecretStore.swift`**: Stores Ollama/Gemini API keys in the macOS login Keychain (`com.cristianmunoz.ordivo`) instead of plaintext JSON.
- **`AppPaths.swift`**: Centralized storage paths with compile-time `-D ORDIVO_TESTS` isolation (redirecting all state to ephemeral temp directories and in-memory secrets during tests).

### 5. UI Layer (SwiftUI + AppKit)
- **`MainWindowView.swift`** + **`Theme.swift`** + **`Localization.swift`**: 6-section sidebar shell (`⌘1`–`⌘6`, `⌘,`) with section-specific lighting palettes and instant live bilingual (`Auto / EN / ES`) localization.
- **`HomeView.swift`** + **`FolderScene.swift`**: Animated 3D glass folder driven by real file groups and move progress (respecting *Reduce Motion*).
- **`OrganizeView.swift`**, **`DiscardView.swift`**, **`FileSearchView.swift`**, **`PeopleView.swift`**, **`SpaceView.swift`**, **`HistoryView.swift`**, **`SettingsView.swift`**, **`DownloadCard.swift`**, **`FloatingPanels.swift`**, **`QuickLookPreview.swift`**, **`FirstLaunchView.swift`**, **`MainMenu.swift`**, **`AppDelegate.swift`**.
- **`AppState.swift`**: MainActor coordinator bridging services, persistence (`brain.json` + rolling `brain.backup.json`), and live UI state.

## Compile-Time Profile Isolation (`Profiles/`)

- **`Profiles/Generic.swift`** (committed): Clean neutral categories, rules, and prompts for open-source and shareable builds (`./build.sh --compartir`).
- **`Profiles/Personal.swift`** (gitignored): Optional user-private categories, entities, and voice hints.
- **`Tools/check_profile_leaks.py`**: Verifies that none of `Profile.privateMarkers` appear in tracked source files, docs, tests, or compiled shareable binaries.

## Isolated Test Suite (`Tests/`)

Running `Tests/run.sh` (or `Tests/run.sh --generico`) compiles each workflow test with `-D ORDIVO_TESTS`, guaranteeing complete isolation from the developer's real `Application Support/Ordivo`, Keychain, caches, and LaunchAgents.
