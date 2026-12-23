# OSIA Mobile

OSIA Mobile is the paired companion for the OSIA desktop assistant on Windows,
macOS, and Linux. Text, audio, streaming responses, tool results, and TTS remain
end-to-end protected between the paired phone and PC.

## Production transport behavior

The phone first tries authenticated LAN, discovered through `_osia._tcp.local.`,
then direct WebRTC over an ordered, reliable DataChannel. The public Worker
provides encrypted signaling. Its application relay is disabled.

LAN and WebRTC are enabled automatically by the official release helper. The PC
sends the trusted STUN-only ICE configuration to the mobile app only inside the
authenticated E2E control session. The APK contains no PC host, IP, certificate
pin, pairing alias, STUN-resolved address, token, TURN credential, or other
installation identity.

If NAT or firewall rules prevent a direct connection and LAN is unavailable,
the phone stays offline. OSIA preserves active turns across reconnects.

## Build

From the repository root:

```powershell
flutter pub get
flutter build apk --release
```

`pubspec.yaml` is the canonical source for the app version and build number;
Flutter maps the `+buildNumber` suffix to Android `versionCode`. Keep
`integration_test` in `dev_dependencies`. A release build regenerates Android's
ignored plugin registrant without dev-only plugins, so run the Flutter build
command above instead of editing or committing `GeneratedPluginRegistrant.java`.

Official builds enable LAN, WebRTC and the secure signaling socket. The legacy
`relay_fallback_v1` build flag keeps that socket available for pairing and ICE.
The public Worker decides whether application traffic may use the relay.

The policy-validating helper remains available for official release checks:

```powershell
dart run tool/build_release.dart
```

It validates the machine-readable `assets/production_capabilities.json` policy
and explicitly supplies:

```text
lan_direct_v1=true
webrtc_direct_v1=true
relay_fallback_v1=true
```

The same policy drives the future iOS release path on macOS:

```bash
dart run tool/build_release.dart --platform=ios
```

Use `dart run tool/build_release.dart --validate-only` for a non-building policy
gate. The helper rejects missing/false production capabilities, unknown
arguments, extra manifest fields, static endpoint identity, and a missing
authenticated runtime ICE-consumption path.

Diagnostic development builds stay distinct and may explicitly disable a path,
for example:

```powershell
flutter run --dart-define=lan_direct_v1=false --dart-define=webrtc_direct_v1=false
```

Plain Flutter release builds and the policy-validating helper use the same
transport defaults.

## Platform permissions

Android uses Internet and Wi-Fi multicast state for relay/WebRTC and LAN DNS-SD.
iOS declares local-network and Bonjour access for `_osia._tcp`. Voice commands
retain the existing microphone permission. WebRTC is data-only and adds no
camera permission.

## Pairing and upgrades

Pair once through the app's existing secure pairing flow. Upgrading with the
official artifact preserves secure storage, the paired PC identity, certificate
pin, conversations, and relay route. Production capabilities come from the new
binary and the authenticated PC configuration; users do not enter an IP, pin,
or STUN URL manually.

## Design

- background `#0d0b12`;
- violet accent `#c4b5f5`;
- glass chat surfaces and correlated ordered streaming.

## License

Original OSIA Mobile code, documentation, logo and visual assets use the
[Apache License, Version 2.0](LICENSE), which permits commercial reuse. See [LICENSING.md](LICENSING.md)
and [third-party notices](THIRD_PARTY_NOTICES.md) for fonts, Flutter templates and libraries.
