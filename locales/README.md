# locales

One JSON file per language, flat: `"key": "text"`. `zh-Hans.json` is the source language and must be complete.
Another file may be partial while it is being translated, but the page and the app only switch to a language whose
file has every key: until then everything stays in Chinese, never half one language and half the other
(2026-11-26). A key missing from a complete file (a plural form, say) falls back to Chinese.

- Keys are named by place and end in what the text is for: `.label`, `.hint`, `.title`, `.action`, `.status`,
  `.error`, `.name`. Example: `wheel.settings.confirm.label`.
- Placeholders are `{name}`. A translation must use the same placeholders as the Chinese text.
- A language with plural forms adds `key#one`, `key#other` (the CLDR category of `{count}`) next to the base key.
- The page (`ui/src/i18n`) and the app (`Sources/ds-pad/Localization.swift`) read these same files.

To add a language: add `<language>.json` (BCP 47 tag, e.g. `ja.json`). `npm test` in `ui/` prints which keys it is
still missing; that report is not a failure. Writing rules: `docs/ui-rules.md` §文字.
