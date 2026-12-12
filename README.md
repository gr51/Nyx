<div align="center">

<img src="assets/brand/nyx_static_icon.png" alt="Nyx" width="120" height="120" />

# Nyx

**A local-first native Android roleplay client**

<sub>Named after Nyx (Νύξ), the primordial Greek goddess of the night. Built around quiet nocturnal palettes and paper-and-ink typography for long-form roleplay.</sub>

**English** · [简体中文](README.zh-CN.md)

[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](https://github.com/gr51/Nyx)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Release](https://img.shields.io/badge/Release-v0.1.0-111827)](https://github.com/gr51/Nyx/releases)

</div>

---

Nyx is a local-first Android roleplay client built with Flutter. Character cards, conversations, presets, worldbooks, memories, and vector indexes are stored locally on your device, with no account or cloud backend required. Connect OpenAI-compatible, Anthropic, or Gemini endpoints as needed.

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="assets/readme/chat.png" alt="Native card chat" width="240" /><br /><sub>Native card & script panel</sub></td>
      <td align="center"><img src="assets/readme/session_drawer.png" alt="Session settings" width="240" /><br /><sub>Session settings & bindings</sub></td>
      <td align="center"><img src="assets/readme/workshop.png" alt="Workshop" width="240" /><br /><sub>Workshop & global assets</sub></td>
    </tr>
  </table>
</div>

## Design Language: Night & Ink

**Nyx** takes its name from **Νύξ**, the primordial goddess of night in Greek mythology. The interface stays quiet and low-glare so focus remains on prose, portraits, and interactive scenes:

| Theme Preset | Mood | Surface / Accent | Character |
| --- | --- | --- | --- |
| **Dark Star** (`darkStar`) | Nocturnal | `#0C1212` / `#63C2B8` | Deep obsidian canvas with celadon highlights for late-night reading |
| **Indigo Mist** (`indigoMist`) | Night Stage | `#0E151D` / `#A9C8E8` | Deep indigo night sky with pale starlight accent |
| **Paper Ink** (`paperInk`) | Daylight | `#F5F8F7` / `#1F6B66` | Pale mist paper surface paired with deep celadon ink |
| **Parchment** (`parchment`) | Bookish | `#F4EFE6` / `#3E3022` | Warm parchment tone and sepia ink for novel-style reading |

Reading layouts switch between **Bubble**, **Novel**, and **Visual Novel Stage**, with controls for font size, line height, typeface, bubble radius/blur, and custom backgrounds.

## Architecture

```mermaid
flowchart TB
  subgraph UI["Presentation (Flutter / Riverpod)"]
    Chat["Chat · Search · Bookmarks · Stage"]
    Workshop["Workshop · Library · Assets · Visual Studio"]
  end

  subgraph Core["Native Domain & Services"]
    Session["Session & Message Stream
Branches · Swipes · Story Script"]
    Prompt["Prompt Assembly
Presets · Worldbooks · Regex"]
    Memory["Memory & Compaction
Session/Character Memory · Vector Recall"]
    Engine["Rules · Tables · Variables · Model Routing"]
    ImgGen["Session Image Generation & Cast Profiles"]
  end

  subgraph Plugin["Plugin & Card Runtime"]
    SDK["Public Plugin SDK (ABI v2)
Per-Session Explicit Grants & Leases"]
    Sandbox["Sandboxed Execution
Android WebView / QuickJS"]
    Bundled["Bundled ESM Plugins
Tavern Format · Helper · MVU · HUD"]
    NyxCard[".nyxcard Native Runtime
statusHud · rulePack · Card Scripts"]
  end

  subgraph Storage["Local Persistence"]
    Files["Atomic Files & Managed Assets
Sessions · Cards · Avatars · Backgrounds"]
    SQLite["SQLite / Drift
Catalog · Vectors · Rules · Tables"]
    Keystore["Android Keystore
API Key Storage"]
  end

  UI --> Core
  UI --> Plugin
  Plugin <--> SDK
  SDK <--> Core
  Bundled --> Sandbox
  NyxCard --> Sandbox
  Core --> Storage
```

## Reply Interaction Flow

```mermaid
sequenceDiagram
  actor User
  participant Chat as Chat / Session Controller
  participant Hook as Rules & Plugin Hooks
  participant Prompt as Prompt Assembler
  participant LLM as Model Provider
  participant Store as Local Storage

  User->>Chat: Send message / Regenerate with guidance
  Chat->>Hook: Run beforeSend (rules / plugins)
  Chat->>Prompt: Assemble preset + worldbook + memory + story script + regex
  Prompt->>LLM: Stream completion (with token budget & auto-compaction)
  LLM-->>Chat: Stream tokens
  Chat->>Hook: Run afterReply (variables / summary / rewrite)
  Chat->>Store: Atomic CAS save of session & swipe branch
  Chat-->>User: Update transcript, card panel & optional illustration
```

## Features

### Characters & Personas
- **Multi-format import & export**: Supports `chara_card_v1 / v2 / v3` JSON, embedded `PNG`, `CHARX`, and `.nyxcard`, with managed portraits and offline assets.
- **Personas**: Multiple user personas with custom avatars, configurable globally or per session.
- **Group chats & layouts**: Sequential, triggered, or manual group turns; Bubble, Novel, and Visual Novel stage layouts with expression sprites.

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

## Project Layout

| Directory | Description |
| --- | --- |
| `lib/app/` | DI, routing, theming, backup & restore |
| `lib/core/` | Platform channels, atomic file storage, Drift/SQLite stores & networking |
| `lib/features/stories/` | Sessions, message stream, generation, branching, search, bookmarks & chat UI |
| `lib/features/library/` | Character library, card codecs, managed assets & export |
| `lib/features/chat_resources/` | Presets, worldbooks, regex rules, quick phrases & prompt assembly |
| `lib/features/memory/` | Session memory, cross-session character memory & vector recall |
| `lib/features/image_generation/` | Session image generation, character appearance & scheduler |
| `lib/features/rules/`, `tables/` | Rule engine and structured tables |
| `lib/features/plugins/` | Plugin contracts, host wiring, JS bridge & package store |
| `plugins/bundled/` | Source code and manifests for bundled ESM plugins |

## Privacy & Local Data

All chats, character cards, memories, presets, and worldbooks stay in the app's local storage. API keys are stored in Android Keystore and sent only to the endpoints you configure.
