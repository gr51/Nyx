# Character-card JSON, PNG, and CHARX export

## Behavior and boundaries

- A labelled action on each library card starts export independently of card selection and prevents duplicate exports while busy.
- Saved cards use their stored V1/V2/V3 JSON, including embedded lorebooks and unknown public extensions. Missing or invalid originals fail explicitly rather than silently falling back to a lossy display-model projection. Built-in cards use the existing V2 metadata projection as their source.
- The data layer removes known private fields and local paths in explicit resource-location fields (`uri`, `url`, `path`, `src`, `href`) from a copy without modifying the source card. Authored prose, regular expressions and opaque extension keys remain intact. Encoding stops as soon as output exceeds 8 MiB, including indentation. The workflow does not read sessions, model configuration or credentials; filtering is not a general-purpose secret detector for arbitrary extension data.
- Android `ACTION_CREATE_DOCUMENT` lets the user choose the destination. Its path is not returned to Dart. Cancellation and failure have distinct typed results; cancellation is silent, while failures use safe messages and a retry action.
- JSON exports metadata only. PNG requires a real, managed PNG portrait; it embeds the card in a cleaned copy and does not bundle other resources. CHARX writes V3 `card.json` at the ZIP root and includes the managed portrait and supported declared assets (static images and WOFF/WOFF2) when available. With no managed portrait and no assets to bundle, a valid saved or built-in card can export a CHARX containing only `card.json`, without a placeholder image. The exporter still rejects unresolved local references it detects and does not fetch remote assets.
- Both character import and smart import can use a declared, embedded static PNG, JPEG or WebP icon as the CHARX portrait, preferring `main`. JPEG and WebP are decoded to a separate managed `portrait.png`; an absent, animated or unusable cover does not prevent importing an otherwise valid archive. Manual avatar selection also accepts JPEG and static WebP.
- Original images that meet the offline asset path rules and budgets (including 512 KiB per file) keep their declared paths and original bytes. When exporting CHARX, a managed PNG can reuse a compatible PNG cover path, but never a JPEG/WebP path. The retained source stays a separate asset, and only the managed PNG is named `main` in the export copy. Authored resource references are not rewritten. A declared local asset that could not be retained still blocks package export if its reference cannot be resolved.
- Original metadata is authoritative; later session overrides and workshop worldbook edits are not merged. Temporary-catalog cards must be imported normally first.
- Existing favorites, local tags, combination filters and sorting remain available and independent of export. Their sidecar data is neither exported nor changed. Editing, deletion and chat import/export are separate features.

## Layering

UI calls `LibraryViewModel` and the `CharacterRepository` domain boundary, never files or Android APIs. Domain models define export outcomes; the data layer locates, encodes and filters card metadata; `core/platform` defines document saving, implemented by the Android plugin. No third-party dependency or other platform project was added.

The inspected `file_selector_android` 0.5.2+11 does not provide the needed save-location API. A separate document-save channel therefore handles Android document creation without changing the existing import picker.

## Archive evidence consulted before implementation

Paths below are relative to `E:/Project/yetan-learning-archive/Tavern-App-Assessment/`. These were targeted behavioral references only; no upstream source or assets were copied.

- SillyTavern snapshot `06bde939`: `source/SillyTavern/src/endpoints/characters.js:1646` and `source/SillyTavern/src/endpoints/characters.js:498` demonstrate explicit JSON export and removal of private chat/favorite state.
- TauriTavern snapshot `85dc9908`: `source/TauriTavern/src-tauri/crates/tt-application/src/services/character_service.rs:544` and `source/TauriTavern/src-tauri/crates/tt-application/src/services/character_service.rs:820` use stored card JSON for export and sanitize it.
- Liyuan snapshot `f7a14154`: `source/Liyuan/skills/card-authoring/references/export.md:1` documents preserving embedded lorebooks and unsupported public extensions while excluding internal state.
- dsh-tavern snapshot `f480b3c5`: `source/dsh-tavern/tavern-plugin/lib/domain/dsh-card-export.js:1`, `source/dsh-tavern/tavern-plugin/lib/domain/card-export-settings.js:1` and `source/dsh-tavern/tavern-plugin/lib/domain/dsh-card-export-projection.js:1` export a copy and exclude player-local stage choices.
- For portraitless CHARX, `source/SillyTavern/src/charx.js:66` reads root `card.json` and falls back to the reader's default avatar without an embedded icon. `source/dsh-tavern/tavern-plugin/lib/domain/card-archive.js:97` reads the same root entry, and `source/dsh-tavern/tavern-plugin/lib/domain/card-assets.js:277` writes V3 metadata plus optional files, using `ccdefault:` when no cover is available.

## Changed paths

Domain and data:

- `lib/features/library/domain/models/character_export.dart`
- `lib/features/library/domain/repositories/character_repository.dart`
- `lib/features/library/data/services/character_card_encoder.dart`
- `lib/features/library/data/repositories/local_character_repository.dart`

Platform:

- `lib/core/platform/local_document_save.dart`
- `android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentSavePlugin.kt`
- `android/app/src/main/kotlin/app/nyx/nyx/MainActivity.kt`

Presentation:

- `lib/features/library/presentation/view_models/library_view_model.dart`
- `lib/features/library/presentation/pages/library_page.dart`
- `lib/features/library/presentation/widgets/library_content.dart`
- `lib/features/library/presentation/widgets/library_character_tile.dart`
- `lib/features/library/presentation/widgets/character_export_feedback.dart`

Test coverage:

- `test/core/platform/local_document_save_test.dart`
- `test/features/library/data/services/character_card_encoder_test.dart`
- `test/features/library/data/repositories/character_export_test.dart`
- `test/features/library/presentation/view_models/character_export_view_model_test.dart`
- `test/features/library/presentation/pages/character_export_page_test.dart`
- `test/support/memory_character_repository.dart`

Documentation:

- `README.md`
- `docs/character-card-export.md`

## Validation and remaining limitations

Historical validation on the isolated export branch (`6e7098b`): coordinator review corrected over-broad path filtering, bounded UTF-8 encoding during output, and the UI test's tooltip/semantics handling; analysis had no issues, 1147 tests passed, and the Android debug APK built successfully. These results predate composition with favorites and tags and are not validation of the composed revision.

Integration review preserved the existing organization sidecar, combined filters and sorting, and added a regression-test source for their independence from export. At the user's explicit request, no analyzer, tests (including that new regression) or builds were run for this composition. No device installation or real document-provider interaction was performed; destination-provider behavior and lifecycle/rotation remain unverified.

Provider failure or process termination may leave an empty or partially written destination document; process-death recovery is not claimed. Known-field/path privacy filtering also requires coordinator verification and cannot identify arbitrary encoded secrets in unknown extensions.
