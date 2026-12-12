<div align="center">

<img src="assets/brand/nyx_static_icon.png" alt="Nyx" width="120" height="120" />

# Nyx

**A local-first native Android roleplay client. Ready out of the box, extensible by design.**

**English** · [简体中文](README.zh-CN.md)

[![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)](https://github.com/gr51/Nyx)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Version](https://img.shields.io/badge/Version-0.1.0-111827)](https://github.com/gr51/Nyx/releases)

</div>

---

Nyx is a native Flutter roleplay application built from the ground up around **local-first ownership and clean layering**. Without installing a single plugin or running any embedded card script, you can import character cards, manage presets and worldbooks, run stories, branch conversations, and pick up right where you left off.

When you want deeper gameplay, Nyx exposes a public plugin SDK and sandboxed runtime so SillyTavern compatibility, status HUDs, declarative rules, tables, and card scripts run as **explicitly granted extensions** instead of being tangled into the core.

## Is Nyx for you?

- **You want native mobile performance**: Built in Flutter for Android with in-place search and bookmark jumping, prewarmed card assets, and low-overhead rendering.
- **You care about local ownership**: Sessions, cards, personas, worldbooks, memories, and vector indexes live on your device. API keys are stored in system secure storage, with atomic backup and restore.
- **You use both native cards and the Tavern ecosystem**: Imports `V1 / V2 / V3`, `PNG`, `CHARX`, and `.nyxcard` cards. Bundled plugins bring Tavern worldbooks, regex, MVU variables, and script APIs through the public SDK.
- **You treat roleplay as long-form storytelling**: Includes Regenerate with Guidance, multi-act Story Scripts, multi-character group chats, cross-session character memory, token-threshold auto-compaction, and session-level image generation.

## Key Features

### Characters & Personas
- **Multi-format import & export**: Supports `chara_card_v1 / v2 / v3` JSON, embedded `PNG`, `CHARX`, and native `.nyxcard`, with managed offline portraits, expressions, and font assets.
- **Flexible personas**: Maintain multiple user personas with managed avatars, switchable globally or per session.
- **Group chats & reading layouts**: Turn-based, triggered, or manual group conversations, paired with Bubble, Novel, and Visual Novel stage layouts with expression sprites.

### Conversations, Story & Memory
- **Rich message stream**: Multi-candidate swipes, inline editing, deletion, visibility toggles, Regenerate with Guidance, conversation branching, in-place search, and bookmark navigation.
- **Story Script**: Structured plot outline with up to 64 acts, per-act goals, and configurable prompt injection depth.
- **Dual-layer memory & compaction**: Session memory and cross-session character memory (with promotion and physical deletion), local SQLite vector recall, auto-summary, and token-threshold context compaction.

### Prompts, Models & Image Generation
- **Prompt engineering**: Presets with ordered prompt groups, context token budgets, generation triggers, recursive worldbooks (sticky / cooldown / delay), and scoped regex rules.
- **Multi-provider routing**: OpenAI-compatible, Anthropic, and Gemini endpoints, auxiliary model routing (summary / translation / compaction), and local usage accounting.
- **Session Visual Studio**: Scene-aware image generation with character appearance profiles, present-cast selection, and one-tap portrait/persona assignment.

### Plugin Architecture & NyxCard
- **Decoupled core**: Core owns messages, variables, resources, rules, tables, and persistence. Tavern format import, Tavern Helper APIs, and MVU semantics are delivered as bundled ESM plugins on top of the public SDK (ABI v2).
- **NyxCard native runtime**: `.nyxcard` supports declarative `statusHud`, `rulePack` triggers (`beforeSend`, `afterReply`, etc.), card-level preferences, and explicitly authorized embedded ESM scripts.
- **Strict isolation**: Per-session plugin grants and leases, isolated per-plugin file storage, and sandboxed WebView / QuickJS execution.

## Architecture Overview

| Directory | Responsibility |
| --- | --- |
| `lib/app/` | Composition root, DI, routing, theming, backup & restore |
| `lib/core/` | Platform bridges, atomic storage, Drift/SQLite stores, networking |
| `lib/features/stories/` | Sessions, message stream, generation, branching, search, chat UI |
| `lib/features/library/` | Character library, card codecs, managed assets & export |
| `lib/features/chat_resources/` | Presets, worldbooks, regex rules, quick phrases & prompt assembly |
| `lib/features/memory/` | Session memory, cross-session character memory & vector search |
| `lib/features/image_generation/` | Session image generation, cast profiles & scheduler |
| `lib/features/rules/`, `tables/` | Native rule engine and structured tables |
| `lib/features/plugins/` | Public SDK contracts, host wiring, JS bridge & package store |
| `plugins/bundled/` | Source code and manifests for bundled ESM plugins |

## Quick Start

### Prerequisites
- Flutter SDK (Dart `^3.14.0`)
- Android SDK
- Python 3 (only needed when repacking `plugins/bundled/`)

### Build & Run

```bash
# Install dependencies
flutter pub get

# Run static analysis
flutter analyze lib/

# Run on a connected Android device or emulator
flutter run

# Build Android release APK
flutter build apk --release
```

After modifying any bundled plugin under `plugins/bundled/`, repack the TPG artifacts:

```bash
python tool/pack_bundled_plugins.py
```

## Documentation

- [Product & Module Guide (Chinese)](docs/业务说明.md)
- [Development Conventions (Chinese)](docs/开发规范.md)

## Privacy & Local Data

Nyx requires no account and includes no cloud sync backend. All chats, character cards, memories, presets, and worldbooks stay on your device. Model and image generation API keys are saved in Android Keystore via system secure storage and are sent only to the endpoints you configure.
