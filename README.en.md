<div align="center">
  <img src="assets/brand/nyx_static_icon.png" width="96" height="96" alt="Nyx" />
  <h1>Nyx</h1>
  <p><strong>A native Android AI roleplay client: fully compatible with SillyTavern character cards, presets, worldbooks, and regex rules. Chat out of the box with a visual novel stage, long-term memory, and sandboxed plugins.</strong></p>

  <p>
    <a href="https://github.com/gr51/Nyx/releases">Releases</a> &nbsp;|&nbsp;
    <a href="https://discord.gg/QQJGsDEFne">Discord</a> &nbsp;|&nbsp;
    <a href="README.md">中文</a> &nbsp;|&nbsp;
    <a href="README.en.md">English</a>
  </p>

  <p>
    <a href="https://github.com/gr51/Nyx/releases"><img src="https://img.shields.io/github/v/release/gr51/Nyx?style=flat-square&label=release&sort=semver" alt="Release" /></a>
    <a href="https://discord.gg/QQJGsDEFne"><img src="https://img.shields.io/badge/Discord-Join%20Community-5865F2?style=flat-square&logo=discord&logoColor=white" alt="Discord" /></a>
    <a href="https://github.com/gr51/Nyx/stargazers"><img src="https://img.shields.io/github/stars/gr51/Nyx?style=flat-square&label=stars" alt="Stars" /></a>
    <a href="https://github.com/gr51/Nyx/blob/main/LICENSE"><img src="https://img.shields.io/github/license/gr51/Nyx?style=flat-square&label=license" alt="License" /></a>
    <img src="https://img.shields.io/badge/platform-Android%208.0%2B-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Platform" />
    <img src="https://img.shields.io/badge/flutter-3.x-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter" />
  </p>
</div>

---

Roleplaying with AI on mobile often means wrestling with self-hosted servers, sluggish web wrappers, or broken layouts and lost context.

> **Open your phone and get a fast, refined, extensible native roleplay client.**

Built with Flutter for Android, Nyx **imports SillyTavern character cards, presets, worldbooks, and regex rules directly**—migrate your existing resources with zero cost. Switch freely between Bubble, Novel, and Visual Novel Stage layouts, and connect any OpenAI-compatible, Anthropic, or Gemini endpoint. All chats and assets stay on your device, never touching a third-party server.

<div align="center">
  <table>
    <tr>
      <td align="center"><img src="assets/readme/chat.png" alt="Native card chat" width="240" /><br /><sub>Native card & visual novel stage</sub></td>
      <td align="center"><img src="assets/readme/theme_light.png" alt="Themes & layouts" width="240" /><br /><sub>Four themes & three reading layouts</sub></td>
      <td align="center"><img src="assets/readme/session_drawer.png" alt="Session settings" width="240" /><br /><sub>Session settings & resource bindings</sub></td>
    </tr>
  </table>
</div>

---

## Features

- **Multi-format Character Cards & Personas**: Import and export SillyTavern-standard `chara_card_v1 / v2 / v3` JSON, embedded `PNG`, `CHARX`, and `.nyxcard`; managed portraits and offline assets, multiple user personas, group chats (sequential / triggered / manual turns), and expression sprites.
- **Three Reading Layouts & Four Themes**: Switch between **Bubble**, **Novel**, and **Visual Novel Stage (Galgame)** layouts with four light/dark presets (`Dark Star`, `Indigo Mist`, `Paper Ink`, `Parchment`) and customizable typography.
- **Full Conversation Controls**: Multi-candidate swipes, inline editing/deletion/hiding, Regenerate with Guidance, branching, in-session search, timeline bookmarks, and story backlog.
- **Story Script, Memory & Compaction**: Plot outlines with up to 64 acts, session and cross-session character memories, SQLite vector recall, auto-summary, and token-threshold context compaction.
- **Prompt Resources & Multi-Provider Routing**: Ordered preset groups, context token budgets, generation triggers, recursive worldbooks (sticky / cooldown / delay), regex rules, quick phrases, per-session model overrides, auxiliary routing (summary / translation / compaction), and usage stats.
- **Session Image Generation**: Automatic or on-demand scene illustrations, character visual profiles, present-cast selection, and one-tap portrait/persona assignment.
- **Plugins & Native Card Scripts**: Bundled ESM plugins (Tavern format import, Tavern Helper APIs, MVU variables) plus external TPG packages; card scripts run inside sandboxed QuickJS-NG / WebView environments with per-session authorization.

---

## Compared to a Web-Wrapped Tavern

| | Nyx | Mobile browser + SillyTavern server |
| --- | --- | --- |
| Setup | Install the APK and chat | Requires a self-hosted server (Termux / PC / VPS) |
| Interaction | Native UI, smooth gestures & animations | Web wrapper with desktop-oriented layout and input |
| Data storage | Fully local, no server dependency | Tied to the server's lifetime; migrating devices is manual |
| Resource compatibility | Direct import of Tavern cards / presets / worldbooks / regex | Native |
| Reading layouts | Bubble / Novel / Visual Novel Stage | Single web layout |
| API keys | Encrypted in Android Keystore | Stored in plaintext server config |

---

## Download & Install

Download the latest Nyx APK from [GitHub Releases](https://github.com/gr51/Nyx/releases). One APK supports both arm64-v8a and x86_64 devices. The offline speech engine requires arm64-v8a.

Requirements: Android 8.0 (API 26) or higher.

**Upgrading from 0.2.6:** Download the new APK in a browser and install it over your existing copy of Nyx. Keep the original app installed.

**From 0.2.7 onward:** Go to **Settings → Check for updates** and select **Update in app**. Nyx verifies the APK before opening the Android installer. If Android asks for permission, allow Nyx to install unknown apps, return to Nyx and tap **Install now**.

---

## Quick Start

1. Install and launch Nyx, then go to **Model Settings → Providers** to add your API endpoint (OpenAI-compatible, Anthropic, or Gemini).
2. Open **Characters** and import `.png`, `.json`, `.charx`, or `.nyxcard` cards, or try the built-in native card.
3. Manage global presets, worldbooks, regex rules, quick phrases, and plugins in **Workshop**.
4. Inside a chat, open the **Current Session Drawer** from the top-right to switch layouts, models, bound resources, or plugin permissions.

---

## FAQ

**Does it need internet access?**
Online models, update checks and downloads require internet access. Nyx checks GitHub for updates on launch and sends no telemetry.

**Are my API keys safe?**
Keys are encrypted in the Android Keystore and sent only to the endpoints you configure.

**iOS or Windows version?**
Currently Android-only; iOS and desktop builds depend on community demand.

**How painful is migrating from SillyTavern?**
Character cards (`PNG` / `JSON` / `CHARX`), presets, worldbooks, and regex rules all import directly. Existing chat history cannot be migrated yet.

**How do I back up my data?**
Everything lives in the app's local directory; backing up that directory restores everything.

---

## Architecture

<details>
<summary>Expand architecture diagram</summary>

<div align="center">
  <img src="assets/readme/architecture.svg" alt="Nyx Architecture" width="760" />
</div>

</details>

---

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

# Build one release APK for arm64-v8a and x86_64
flutter build apk --release --target-platform android-arm64,android-x64
```

After modifying bundled plugins under `plugins/bundled/`, repack the artifacts:

```bash
python tool/pack_bundled_plugins.py
```

---

## Privacy & Data

- All chats, character cards, memories, presets, and worldbooks are stored locally in the app's device directory.
- API keys are stored in Android Keystore and sent only to the model endpoints you configure.

---

## Acknowledgements

- Thanks to the following reference projects for design inspiration: [SillyTavern](https://github.com/SillyTavern/SillyTavern) · [TauriTavern](https://github.com/Darkatse/TauriTavern)

## License

- Licensed under the [GNU Affero General Public License v3.0 (AGPLv3)](LICENSE).
- Bundled third-party components (QuickJS-NG, Vue, jQuery, Lodash, Zod, YAML, Tiktoken, etc.) retain their respective original licenses (MIT / ISC).
