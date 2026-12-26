# Security Policy

## Privacy & Permissions Transparency

Ordivo is designed as a **local-first, zero-telemetry** macOS application:

- **No analytics or background phone-home:** Ordivo sends zero usage telemetry.
- **100% on-device defaults:** Local ML classification, PDF/Office text extraction, Apple Vision OCR, SFace Core ML face recognition, SHA-256 deduplication, and `⌘F` search run entirely on your Mac.
- **Optional external AI providers:** File content is only sent to an AI if you explicitly configure **Ollama Cloud** or **Google Gemini** in *Settings → Intelligence*, and only for files you choose to classify with AI.
- **API keys:** A saved key is read from the Keychain, and sent to its own service, only while that AI is the one chosen.
- **Update check:** Once a day Ordivo reads this project's public GitHub release page to tell you about new versions. GitHub sees your IP address, as with any visit; Ordivo adds no identifier or usage data, and never installs anything by itself. Turn it off in the menu *Ordivo → Check Once a Day*.
- **Cloud backup:** Files are only uploaded to the cloud service you set up in *Settings → Disk & Cloud*.
- **Keychain storage:** API keys are stored in the macOS login Keychain (`SecretStore.swift`), never written to `brain.json`.
- **Non-destructive file safety:** Ordivo verifies SHA-256 before removing source copies on cross-volume moves, protects `.git` repositories and `.env` files during cache/duplicate cleanup, and sends discarded files exclusively to the macOS Trash (never empties Trash).
- **Permissions used:**
  - *Files & Folders:* Only folders you explicitly select or configure (e.g., Downloads, destination drive).
  - *Microphone & Speech Recognition (optional):* Only when you click the `🎙` voice dictation button; transcription uses macOS `SFSpeechRecognizer` in on-device mode only. If your Mac cannot transcribe the language offline, dictation stays off instead of using a server.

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
