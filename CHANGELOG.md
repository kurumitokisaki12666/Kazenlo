# Kazenlo

## 0.6.1 (Android arm64 candidate, build 55)

- Render the home screen directly. Reuse the theme palette and simplify glass surfaces across tabs.
- Keep unsubmitted Android edits in encrypted local drafts. Reopen the same editor to resume. Explicit cancellation discards the draft.

## 0.6.0 (Android arm64 candidate, build 53)

- Move Android VPN and AvenRoute ownership into the private :vpn service process. Retire the Flutter UI on background and reconnect over Binder on return.
- Use one shared Aurora backdrop, a Prism glass connection panel and adaptive quality with manual overrides. Distinguish per-process RSS from PSS sampling.
- Validate TLS for subscriptions and speed tests. Do not retry a failed proxied subscription directly.
- Add emulator coverage for VPN consent, UI retirement, PID continuity and disconnect. Physical arm64 measurements and the 500 ms cold-start target remain open.

## 0.5.2 (Android candidate)

- Require a dedicated certificate for distribution. The Android debug key is no longer used for release builds.
- Bind core ownership to the app process, retain session data in memory only and verify the controller on Activity recreation.
- Pass IPv6 state to AvenRoute 0.3.5, default to MTU 1400 and merge DNS game filters when unspecified.
- Save YAML by profile identity, support clearing subscription metadata and confirm private QR sharing after capacity checks.

Existing debug-signed v0.5.1 installations cannot assume in-place updates with a different signing identity. Test migration and back up user data privately before any uninstall. Do not distribute unsigned builds.
