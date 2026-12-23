# Security Policy

## Privacy & Permissions Transparency

Ordivo is designed as a **local-first, zero-telemetry** macOS application:

- **No analytics or background phone-home:** Ordivo sends zero usage telemetry.
- **100% on-device defaults:** Local ML classification, PDF/Office text extraction, Apple Vision OCR, SFace Core ML face recognition, SHA-256 deduplication, and `⌘F` search run entirely on your Mac.
- **Optional external AI providers:** Network requests are only made if you explicitly configure **Ollama Cloud** or **Google Gemini** in *Settings → Intelligence*, and only for files you choose to classify with AI.
- **Keychain storage:** API keys are stored in the macOS login Keychain (`SecretStore.swift`), never written to `brain.json`.
- **Non-destructive file safety:** Ordivo verifies SHA-256 before removing source copies on cross-volume moves, protects `.git` repositories and `.env` files during cache/duplicate cleanup, and sends discarded files exclusively to the macOS Trash (never empties Trash).
- **Permissions used:**
  - *Files & Folders:* Only folders you explicitly select or configure (e.g., Downloads, destination drive).
  - *Microphone & Speech Recognition (optional):* Only when you click the `🎙` voice dictation button; transcription uses macOS `SFSpeechRecognizer`.

## Supported Versions

| Version | Supported |
|---|---|
| `1.0.x` | Yes |

## Reporting a Vulnerability

If you discover a security or data-safety vulnerability (for example, path traversal in the MCP server, unintended deletion outside Trash, Keychain handling issues, or profile leak bypasses):

1. **Please do NOT open a public GitHub issue** with exploit details.
2. Use GitHub's **Private Vulnerability Reporting** under the repository's **Security → Advisories** tab, or contact the maintainer (`@csmunozgonzalez`) directly.
3. Include macOS version, Ordivo version, reproduction steps, and impact.

We aim to acknowledge reports within 72 hours and ship a verified fix with a regression test promptly.
