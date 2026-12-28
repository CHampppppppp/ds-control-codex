# DS Control

Rules for anyone (person or agent) changing this repository. Details are in the documents named here.

## Interface

- **Only the building blocks.** Every control and layout comes from `ui/src/blocks/`. No new input, row style,
  segmented control, tab bar or page layout in a page. If a block lacks something, give the block a parameter.
  Rules: [docs/ui-rules.md](docs/ui-rules.md).
- **Pages follow the design brief.** Look, themes, page prototypes and the text budget are set by
  [docs/design.md](docs/design.md); every page change answers its ten questions (§6) in the pull request.
- **Text only in the dictionary.** Nothing the user reads is written in TSX or Swift. Add a key to
  `locales/zh-Hans.json` and read it with `t(key)` (page) or `L10n.t(key)` (app). Writing rules and length warning thresholds are
  in `docs/ui-rules.md` §文字.
- **The controller walks everything.** Navigation lives in `ui/src/pad/`; a page never handles direction keys itself.
  A custom editor (a curve, a timeline) registers as one in `ui/src/rules/rules.ts`.
- **Every new event or feedback has a voice-coil cue** (PCM; it must also sound over Bluetooth). In a block:
  `usePadCue()`.
- **Equal data is not equal feel.** A cue of a new length (one Bluetooth report, two to five, six or more), or any change
  to the Bluetooth audio packet, is measured on the controller with the accelerometer bench
  (`BluetoothClickHardwareTests`) before it is called done; before judging feel over Bluetooth, check the report rate in
  diagnostics (120 or more).
- **Delete is the shared red bin** (`DeleteButton`); rename is the shared pencil (`RenameButton`); copy is the shared
  clipboard (`CopyButton`).

- **A feature is made once, for both systems.** Behaviour, text and what a window shows go into shared code
  (`DSApp`, `DSRuntime`, `DSAudio`, `PickCore`, `ui/`). What only a system can do is a part in `DSApp` (`…Parts`) without a
  default, so the other system does not compile until it gives it too, or says why it has none (`.absent(because:)`).
  `ds-pad` and `WindowsDesk` only make parts. `OneAppTests` reads the source of both systems for ways around that and
  fails on either computer; a difference that stays is registered there with its reason, never made silently.

- **Review copy length on every text change.** From the repository root run
  `node scripts/check-locale-length.mjs`. Review warnings for added or changed keys. Targets are 6 Chinese-character
  units for actions and tabs, 10 for labels and titles, 16 for hints and status, and 24 for errors and confirmations.
  Record why any changed overlong copy is needed in the commit description or the pull request.
  Check the rendered text with long substitutions and in narrow windows, including concatenated text.
  Details and counting rules are in [docs/ui-rules.md](docs/ui-rules.md#长度提醒).

## Checks

The length scanner reports warnings. `npm test` (in `ui/`) and the Swift tests enforce structural rules; a failure names the rule and the block to use.
A new page is covered automatically. There are no pending lists: every rule is a hard failure. Something kept on purpose
is registered with its reason (colours in `ui/src/rules/ownColors.ts`, other style exemptions in `style.ts`).

```sh
node scripts/check-locale-length.mjs
(cd ui && npm run typecheck && npm test)
(cd ui && npm run checks)
node scripts/swift-test-fast.mjs -O
```

`npm run checks` is the edge-cut check and the stray-colour scan (design.md §3.13 A, C): every page × lean −20°/0°/+20° ×
smallest/default/largest window, in the preview with the local Chrome, about a minute and a half. It is a hard failure:
any cut or stray colour fails. It also walks every page, open layer and small window (`ui/scripts/windows.json`: AIDA, the Snap Memo panel, the guide) with the
controller alone (`-- --walk` runs only that): a control it cannot reach, press, leave or see the focus on fails. The Mac app
draws with WebKit, so walk once with `ui/scripts/walk-webkit.swift` on a Mac before packaging. While iterating run
`npm run checks -- --quick` (one window, about 20 s); run the full one once per batch and before packaging.

Tests must not slow iteration down: do not add a test for what an existing one already covers, delete the duplicate when
you find one, and split a slow file (vitest works by file) instead of waiting for it.

`swift-test-fast.mjs -O` runs the whole Swift suite split over the cores with the optimizer on: about 8 s,
against about 75 s for a plain `swift test`. Run a plain `swift test` once before packaging a release.

Whoever touches the virtual microphone, the sound over Hop or the voice key runs the real-Windows check in
[docs/RELEASING.md](docs/RELEASING.md#before-a-windows-package-the-microphone-on-real-windows) before a Windows package.

## Other standing rules

- No new dependencies without the maintainer's say.
- Self-signed packaging only (`scripts/package-app.sh`).
- Ideas, bugs and plans live in the GitHub issues.
