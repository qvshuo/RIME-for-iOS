# AGENTS.md — RIME for iOS

Read this file before modifying the project. It is the authoritative architecture and contributor guide; the README stays concise.

## Identity and layout

Display name: **RIME for iOS**. Project/product: `RIMEForiOS`. Keyboard target: `RIMEKeyboard`. Hostless Swift Testing target: `RIMECoreTests`.

```
App/                         RIMEApp, setup, DictionaryStore, SyncStore, management connection & diagnostics UI, assets
KeyboardExtension/           KeyboardInputController, KeyboardManagement and ExtensionMaintenance
Management/                  Loopback protocol, signed invitations and file transfer
Packages/
  RimeEngine/                librime bridge, RimeContext, RimePaths, bounded engine/keyboard diagnostics
  RimeSync/                  WebDAV transport, credential storage and file orchestration
  KeyboardUI/                SwiftUI panels, KeyboardSessionModel, geometry and static layouts
Tests/
  Input/                     Shift, routing, real librime and host marked text
  Layout/                    Row/grid geometry and theme contrast
  Management/                Signed invitations and peer proof verification
  Sync/                      Paths/XML, credentials and download/upload failures
  Diagnostics/               Bounded writes, UTF-8 tails and session ownership
  Rendering/                 Panel intrinsic sizes
Frameworks/                  Committed binary xcframeworks
Resources/SharedSupport/     Pinned base RIME files referenced by App/DictionarySources.json
scripts/                     Optional engine/data rebuilding
images/                      README logo (logo.png) and screenshots/
project.yml                  XcodeGen source of truth
RIMEForiOS.xcodeproj/         Generated project and shared schemes
README.md                    Installation and privacy
THIRD-PARTY-NOTICES.md       Bundled component licenses
docs/                        Dependencies and test coverage
```

Bundle IDs: `art.anjing.rimeios`, `art.anjing.rimeios.keyboard`. The shipped targets require no App Group entitlement.

## Build, test and package

Minimum iOS 26, iPhone only. Xcode 27 / Swift 6.4 compiler, Swift 6 language mode; SwiftPM tools 6.4. Edit `project.yml`, then regenerate:

```sh
xcodegen generate --project .
xcodebuild test -project RIMEForiOS.xcodeproj -scheme RIMEForiOS \
  -destination 'platform=iOS Simulator,OS=27.2,name=iPhone Air' \
  -derivedDataPath build/Debug CODE_SIGNING_ALLOWED=NO ARCHS=arm64
xcodebuild -project RIMEForiOS.xcodeproj -scheme RIMEForiOS -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/Release \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
./scripts/package-ipa.sh
```

Binary simulator slices are arm64. Swift Testing results follow an initial XCTest report of zero tests. Self-sign the application and its embedded keyboard extension. Keep the extension when using a re-signing tool.

`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml` are the sole version source. Both plists reference them. The IPA carries the source manifest. The app downloads and deploys a dictionary on first use. Tag CI packages the unsigned IPA and publishes it to GitHub Releases. No management credential ships in the IPA. Do not publish or push without authorization.

## Dependency boundaries

```
RIMEForiOS embeds RIMEKeyboard
RIMEKeyboard → KeyboardUI → RimeEngine
RIMEForiOS → RimeSync → RimeEngine
RIMEForiOS and RIMEKeyboard compile the shared Management protocol
```

The main app displays setup, dictionary preparation and native sync/log management. It links RimeEngine for initial dictionary deployment and leaves input sessions to the extension. Backend/network details stay in RimeSync; RimeEngine remains independent of WebDAV. Keep names tied to responsibilities rather than the product brand. Default to no comments in project-owned Swift source; document durable invariants and contracts in AGENTS.md. Keep upstream headers unchanged; avoid historical comparisons and claims stronger than the implementation.

State ownership:

- `RimeContext`: process engine, `[String]` candidates, preedit and one-shot commit. Internal mutable state is ObservationIgnored and protected by NSRecursiveLock; UI publication runs on the main thread. `hasActiveComposition` is the single lock-protected check for active commit/literal/native input.
- `KeyboardSessionModel`: controller-owned `@MainActor @Observable` session state (layout, language, Shift, host keyboard/return types, `hasInputText`, `candidatesExpanded`, maintenance gate). `KeyboardView` is purely declarative and performs no engine side effects.
- `MarkedTextSession`: tracks `displayedPreedit` and coordinates `MarkedTextWriter` single-shot host updates.
- `DictionaryStore` / `SyncStore`: main-app `@MainActor @Observable` state machines owning dictionary download/install (`RimePaths.preparedDictionaryDirectory`) and WebDAV config/pending sync (`PendingSync.Stage`), including an explicit abandon action for stalled uploads. The extension has no dependency on RimeSync.
- `ExtensionMaintenance`: unified extension-wide mutual exclusion (`Activity`: idle / installingDictionary / syncing), input gate (`isRunning`) and latest persisted merge/export result. The input gate is held during active engine maintenance/replacement.

## Engine and data invariants

- Initialize data_size on RimeTraits, RimeContext and RimeCommit. Zero values silently disable optional fields/context results.
- Setup happens once per process. Concurrent callers await one startup task. Initialize in the background, create/publish the session on the main thread, and serialize all API access under the recursive lock.
- Read get_commit exactly once and retain it until pollCommit consumes it. Never infer a commit merely from process_key returning true.
- librime registers the merged Lua and octagram modules. Call deployer_initialize with the default traits.modules to register levers for user dictionary synchronization.
- The main app runs initial deployment in `RimePaths.preparedDictionaryDirectory` (`Application Support/RIMEForiOS/PreparedDictionary/`), triggered explicitly by the user (no automatic network fetch on launch). After compilation succeeds, only runtime files (`build/`, `opencc/`, `lua/`, `enhanced.gram`, `dictionary-commit`) are retained and transferred over `ManagementWire.queue` in 1 MiB chunks. When the keyboard is enabled, download + deployment seamlessly chains into installation. The extension streams the result to disk, validates it and publishes it inside `RimePaths.dictionaryDirectory`. Manual dictionary updates query GitHub first and skip commits already installed. An update exchanges the staged and active directories atomically and reopens librime under the engine lock in a background task. If the new dictionary fails to load, reopen the previous dictionary. Keep user data and learned entries in their separate directory. Keyboard extension memory limits vary by device and OS.
- Select luna_pinyin, with the first available schema as fallback. There is no runtime schema picker.
- User data is `Application Support/RIMEForiOS/Rime/` in the keyboard extension’s private container. The main app stores WebDAV credentials in its own `Application Support/RIMEForiOS/`. The private containers are separate.
- Never unlink LevelDB LOCK files. Kernel lock lifetime protects the existing inode.
- Maintenance runs on one serial queue, including deferred session cleanup. Owner tokens prevent an old controller from destroying a replacement controller's session. Recreate only after checking native composition, literal composition and pending commit under the lock.

First-time dictionary preparation resolves the latest default-branch commit of qvshuo/luna-pinyin-enhanced. Download one consistent snapshot and verify files against its Git tree. Keep its `default.custom.yaml` byte-for-byte identical to the selected upstream file except for removing the single `- schema: japanese` entry. Keep `luna_pinyin.custom.yaml` verbatim. Exclude the Japanese schema and source dictionaries from the downloaded source set.

Preset pinyin files track rime/rime-luna-pinyin `56b934b`. The base `default.yaml` changes the schema list to luna_pinyin/luna_pinyin_simp and the page size to 9. Essay and symbols come from librime's minimal data. OpenCC data comes from the pinned release. `enhanced.gram` is upstream's committed grammar. List patches require @N or /+/ /= operators.

Select each dependency from its own stable releases. Pin unversioned plugins to tested commits. [Frameworks/versions.json](Frameworks/versions.json) records the source revisions, release archive hashes and device/simulator artifacts.

The build scripts default to `../librime`. Use `RIME_ROOT` to point to a dedicated checkout with the declared dependencies. The build script validates the pins and builds from fresh directories. The OpenCC patch skips host tools and data generation during iOS cross-compilation. `App/DictionarySources.json` records SHA-256 values for the fixed base RIME files. OpenCC data comes from the matching upstream release. Update the sources and manifest together. Run `./scripts/verify-dependencies.sh --binaries` to validate the committed slices without upstream sources.

## Input and appearance

- Manual single/double Shift begins literal composition on the next character, including numbers/fullwidth punctuation. Letters, digits and symbols stay in one candidate until Space, Return or candidate selection commits once. Space confirms without appending a space; without composition it inserts a literal space. English automatic initial uppercase does not start literal composition. Backspace removes a complete Unicode character.
- MarkedTextWriter clears marked text, unmarks, then inserts one combined result. Bare unmark can commit the last letter; multiple proxy insertions can reorder a composition and following symbols in some hosts.
- Backspace with no preedit goes directly to the proxy. Do not add extra context re-reads to the repeat path. Double-space punctuation only follows two literal spaces within 0.35 s; candidate commits and keyboard activation reset it.
- Default requests Chinese; asciiCapable requests English. Other host types fall back to Chinese. Number/symbol pages remain manual layout choices. Return uses the host label without preedit, otherwise ⏎; highlight only when host text exists without preedit.
- SwiftUI colorScheme follows the host. No controller heuristic or pinned override style. Solid keycaps and an opaque preview bubble; dark key overlays assume a #2B2B2B system backdrop. Theme blend tests check this assumption. Keyboard layouts are statically defined in `KeyboardLayouts` (`KeyCapAction` for layout caps, `InputCommand` for controller dispatch).
- Host document identity changes discard old composition, pending Shift literal-composition state, and expanded candidates before processing new input; read the public documentIdentifier through Objective-C because UIKit can temporarily return nil. Hidden controllers reject input and close their management connection. Background context snapshots carry a publication revision and cannot overwrite newer snapshots.
- Input height is 266 pt. Management uses a one-point blank input view and all status remains in the app. A keyboard without a dictionary can still show the setup message and switch control during ordinary input. UIInputView.allowsSelfSizing plus hosting intrinsicContentSize drives system sizing. Mount hosting in viewWillAppear to avoid a loading layout shift.
- Key height 45, row gap 11, horizontal padding 7. RowLayoutMath keeps geometry pure: fixed function keys, elastic space, return-label borrowing, aligned z/s and m/k. Widths/gaps determine actual frames; don't replace them with arbitrary weights.
- Candidate scroll views hide scroll edge blur. Collapsed candidates use natural widths and LazyHStack; expanded candidates use a lazy grid and a stable snapshot. The initial native page has 9 candidates; expansion fetches up to 77. First-row alignment uses the actual selected/unselected cell height. No candidate comments are rendered.
- Finish editing the native form before focusing the dedicated management responder. The system restores the selected keyboard for its `textInputContextIdentifier` when available. The signed invitation is verified before connection. The extension checks Full Access for that operation and reports denial through the dedicated responder. The app does not probe network or keyboard permissions at launch.

## Synchronization and diagnostics

Credentials require HTTPS without embedded auth/query/fragment, safe relative paths and a one-component device ID. Defaults: Rime_Sync and iPhone. The app tests connectivity with a 15-second resource deadline before saving. Saving settings does not require keyboard access. The saved configuration survives updates that keep the same app container.

Manual sync downloads at most two device folders concurrently before contacting the keyboard. Uploads use optimistic concurrent PUTs and create parent directories via MKCOL only on 404/409. Only luna_pinyin_extended.userdb.txt and custom_phrase.txt are transferred. The extension preserves local phrases when contents disagree and imports matching remote phrases only when no local file exists. Engine maintenance merges dictionaries and skips rewriting `installation.yaml` when unchanged. The extension keeps its latest merge result for retrieval. The app persists a bounded export for retry and records the destination without the password. Retry uploads the same export. An interrupted or unknown local merge is not replayed automatically.

Engine logs: Logs/engine.log. Keyboard logs: Logs/Keyboard/keyboard.log. BoundedLogFile serializes writes with a persistent FileHandle; each has one current and one previous file at 256 KiB each, including oversized legacy truncation. Native logging starts at warning and writes to stderr. Never record keystrokes/passwords. PID/session markers indicate incomplete cleanup, not proof of a crash.

Management is user initiated. The app listens on an ephemeral IPv4 loopback port on a background queue (`ManagementWire.queue`). Local TCP is plaintext. Both peers prove that they can derive the same installation identity from the containing app's bundle path and the current invitation. The identity is not written to disk or bundled in the IPA. This check is not OS-backed peer attestation. Commands and file lists are bounded and typed. Management handshake keeps a 1.2s silent grace window (`ManagementSession.activeActivity`) before surfacing `ManagementSession.Prompt.awaitingSwitch`; the hidden 1×1 `ManagementField` clears `inputAssistantItem` and disables text-input assistants. Close the transport on dismissal/background. The app records the pending sync ID after authentication and before dispatch. Query that ID to recover a disconnected exchange.

The log page caches the latest keyboard snapshot as raw UTF-8 bytes (`RIMEForiOS-diagnostics.log` + `UserDefaults` timestamp), merges live `AppDiagnostics` events, loads/saves and chunks logs off the main thread, and renders with lazy `ScrollView` + `LazyVStack` + `.defaultScrollAnchor(.bottom, for: .initialOffset)`. Refresh requests a new snapshot from the keyboard. The cached snapshot can be viewed or shared after dismissal.

## Verification and scope

See docs/testing.md for core coverage. Validate geometry, input commits, sync failures and retry and bounded logging; do not multiply tests of trivial aliases, literal UI text or cosmetic timing. Liquid Glass needs a running UIKit host for visual checks, not ImageRenderer. Do not claim simulator observations are device memory measurements or that mocked transport tests establish real WebDAV interoperability.

README edits correct facts or remove clutter; no expanded marketing, gesture tables or usage sections. Source is MIT; bundled binaries/data retain their licenses in THIRD-PARTY-NOTICES.md. Evaluating GPL upstream code does not authorize copying it into MIT source.
