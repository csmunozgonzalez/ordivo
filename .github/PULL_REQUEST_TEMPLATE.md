## Summary

<!-- Briefly describe what this PR changes and why. -->

## Verification Checklist

- [ ] Built cleanly with `./build.sh --compartir`
- [ ] Passed `Tests/run.sh --generico` with zero failures
- [ ] Passed `python3 Tools/check_profile_leaks.py .` (no personal data or hardcoded `/Users/...` paths)
- [ ] Non-destructive safety verified (SHA-256 verification / macOS Trash only / Undo works)
- [ ] Contributions are licensed under **GNU GPLv3**
