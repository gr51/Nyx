<div align="center">

<img src="assets/brand/nyx_static_icon.png" alt="Nyx" width="120" height="120" />

# Nyx

**A local-first native Android roleplay client**

<sub>Named after Nyx (Νύξ), the primordial Greek goddess of the night.</sub>

**English** · [简体中文](README.zh-CN.md)

[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](https://github.com/gr51/Nyx)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Release](https://img.shields.io/badge/Release-v0.1.0-111827)](https://github.com/gr51/Nyx/releases)

</div>

---

Nyx is a local-first Android roleplay client built with Flutter. Character cards, conversations, presets, worldbooks, memories, and vector indexes are stored locally on your device. Connect OpenAI-compatible, Anthropic, or Gemini endpoints as needed.

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="assets/readme/chat.png" alt="Native card chat" width="240" /><br /><sub>Native card & script panel</sub></td>
      <td align="center"><img src="assets/readme/session_drawer.png" alt="Session settings" width="240" /><br /><sub>Session settings & bindings</sub></td>
      <td align="center"><img src="assets/readme/workshop.png" alt="Workshop" width="240" /><br /><sub>Workshop & global assets</sub></td>
    </tr>
  </table>
</div>

## Architecture

<div align="center">
  <img src="assets/readme/architecture.svg" alt="Nyx Architecture" width="760" />
</div>

## Themes & Layouts

Includes four light/dark presets and three reading layouts (**Bubble**, **Novel**, and **Visual Novel Stage**):

| Theme Preset | Mode | Background / Accent |
| --- | --- | --- |
| **Dark Star** (`darkStar`) | Dark | `#0C1212` / `#63C2B8` |
| **Indigo Mist** (`indigoMist`) | Dark | `#0E151D` / `#A9C8E8` |
| **Paper Ink** (`paperInk`) | Light | `#F5F8F7` / `#1F6B66` |
| **Parchment** (`parchment`) | Light | `#F4EFE6` / `#3E3022` |

## Features

### Characters & Personas
- **Multi-format import & export**: Supports `chara_card_v1 / v2 / v3` JSON, embedded `PNG`, `CHARX`, and `.nyxcard`, with managed portraits and offline assets.
- **Personas**: Multiple user personas with custom avatars, configurable globally or per session.
- **Group chats & stage**: Sequential, triggered, or manual group turns with expression sprites.

### Conversations, Story & Memory
- **Message stream**: Multi-candidate swipes, inline editing, deletion, visibility toggles, Regenerate with Guidance, branching, in-place search, and bookmark jumping.
- **Story Script**: Plot outline with up to 64 acts, per-act goals, and configurable prompt injection depth.
- **Memory & compaction**: Session memory, cross-session character memory (with promotion and deletion), local SQLite vector recall, auto-summary, and token-threshold context compaction.

### Presets, Worldbooks, Models & Image Generation
- **Prompt resources**: Presets with ordered prompt groups, context token budgets, generation triggers, recursive worldbooks (sticky / cooldown / delay), regex rules, and quick phrases.
- **Multi-provider routing**: Multiple model endpoints, per-session overrides, auxiliary model routing (summary / translation / compaction), and local usage stats.
- **Session image generation**: Scene-based illustration generation, character appearance profiles, present-cast selection, and one-tap portrait/persona assignment.

### Plugins & Extensions
- Includes bundled ESM plugins (Tavern format import, Tavern Helper APIs, MVU variables, status HUD) and supports external TPG packages.
- Per-session plugin authorization; card scripts run in sandboxed WebView / QuickJS environments.
- Supports `.nyxcard` declarative status HUDs, trigger rules, card-level preferences, and embedded scripts.

## Download

Grab the APK for your device architecture from [Releases](https://github.com/gr51/Nyx/releases):

| File | Target ABI |
| --- | --- |
| `nyx-v0.1.0-android-arm64-v8a.apk` | 64-bit ARM Android phones & tablets (recommended) |
| `nyx-v0.1.0-android-armeabi-v7a.apk` | 32-bit ARM Android devices |
| `nyx-v0.1.0-android-x86_64.apk` | x86_64 emulators or tablets |
| `nyx-v0.1.0-android-universal.apk` | Universal APK (all ABIs) |

## Build from Source

### Prerequisites
- Flutter SDK (Dart `^3.14.0`)
- Android SDK (`minSdk 26`)
- Python 3 (only needed when repacking `plugins/bundled/`)

### Commands

```bash
# Install dependencies
flutter pub get

# Static analysis
flutter analyze lib/

# Run on a connected Android device
flutter run

# Build split-per-abi release APKs
flutter build apk --release --split-per-abi

# Build universal release APK
flutter build apk --release
```

After modifying bundled plugins under `plugins/bundled/`, repack the artifacts:

```bash
python tool/pack_bundled_plugins.py
```

## Privacy & Local Data

All chats, character cards, memories, presets, and worldbooks stay in the app's local storage. API keys are stored in Android Keystore and sent only to the endpoints you configure.
