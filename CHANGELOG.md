# Kazenlo

## 0.5.2 (Android candidate)

- Require a dedicated certificate for distribution. The Android debug key is no longer used for release builds.
- Bind core ownership to the app process, retain session data in memory only and verify the controller on Activity recreation.
- Pass IPv6 state to AvenRoute 0.3.5, default to MTU 1400 and merge DNS game filters when unspecified.
- Save YAML by profile identity, support clearing subscription metadata and confirm private QR sharing after capacity checks.

Existing debug-signed v0.5.1 installations cannot assume in-place updates with a different signing identity. Test migration and back up user data privately before any uninstall. Do not distribute unsigned builds.
