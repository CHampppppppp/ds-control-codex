# DS Control

Rules for anyone (person or agent) changing this repository. Details are in the documents named here.

## Interface

- **Only the building blocks.** Every control and layout comes from `ui/src/blocks/`. No new input, row style,
  segmented control, tab bar or page layout in a page. If a block lacks something, give the block a parameter.
  Rules: [docs/ui-rules.md](docs/ui-rules.md).
- **Text only in the dictionary.** Nothing the user reads is written in TSX or Swift. Add a key to
  `locales/zh-Hans.json` and read it with `t(key)` (page) or `L10n.t(key)` (app). Writing rules and length warning thresholds are
  in `docs/ui-rules.md` §文字.
- **The controller walks everything.** Navigation lives in `ui/src/pad/`; a page never handles direction keys itself.
  A custom editor (a curve, a timeline) registers as one in `ui/src/rules/rules.ts`.
- **Every new event or feedback has a voice-coil cue** (PCM; it must also sound over Bluetooth). In a block:
  `usePadCue()`.
- **Delete is the shared red bin** (`DeleteButton`); rename is the shared pencil (`RenameButton`).

- **Review copy length on every text change.** From the repository root run
  `node scripts/check-locale-length.mjs`. Review warnings for added or changed keys. Targets are 6 Chinese-character
  units for actions and tabs, 10 for labels and titles, 16 for hints and status, and 24 for errors and confirmations.
  Record why any changed overlong copy is needed in the commit description or task work document.
  Check the rendered text with long substitutions and in narrow windows, including concatenated text.
  Details and counting rules are in [docs/ui-rules.md](docs/ui-rules.md#长度提醒).

## Checks

The length scanner reports warnings. `npm test` (in `ui/`) and `swift test` enforce structural rules; a failure names the rule and the block to use.
A new page is covered automatically. There are no pending lists: every rule is a hard failure. Something kept on purpose
is registered with its reason (colours in `ui/src/rules/ownColors.ts`, other style exemptions in `style.ts`).

```sh
node scripts/check-locale-length.mjs
(cd ui && npm run typecheck && npm test)
swift test
```

## Other standing rules

- No new dependencies without the maintainer's say.
- Self-signed packaging only (`scripts/package-app.sh`).
- Ideas, bugs and plans live in the GitHub issues.
