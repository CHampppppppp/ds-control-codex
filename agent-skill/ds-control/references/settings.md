# DS Control — Settings, Human-Only Rules, History and Batch Apply

Commands: `dsctl settings`, `dsctl set`, `dsctl human-only`, `dsctl history`, `dsctl undo`, `dsctl usage`, `dsctl apply`, `dsctl skill`.

## Settings

`dsctl set <setting> <value> [--app A]`. A value may carry its unit (`0.4s`, `400ms`, `10%`, `15min`, `180hz`); `+20%` and `-10%` change it relatively, `+5` adds. Toggles are `on` / `off`, colours `#rrggbb`. Settings marked Global only cannot be set for one app.

{{settings}}

## Things only the user can change

`dsctl` refuses these. When the user asks you to change one:
1. Say plainly that you can't, with the one-line reason.
2. Tell them exactly where to do it, using the app's own labels (the second place in the table, as the app shows it).
3. If the controller will ask them to confirm, say so and how.
4. Offer what you can still do around it.

Never look for another way. Don't edit `config.json` or `local.json`, don't run `defaults write`, and don't script the app's window.

| name | what | where the user changes it | controller confirmation |
| --- | --- | --- | --- |
{{humanOnly}}

For example, when the user asks you to turn on tidy after recording (in their language):

> I can't turn that on. Only you can: once on, DS Control starts an Agent by itself and sends the text of every recording to that Agent's service. Turn it on in DS Control under the place shown in the table. The controller will ask you to confirm. Once it is on, I can change how notes are tidied.

`dsctl human-only [name]` prints the same list.

## Batching and history

- `dsctl apply <file> [--check]`: write one change command per line (without `dsctl`). Either every line is applied or none is.
- `dsctl history [version|word] [--app A] [--page N]` lists every change newest first, filters by keyword or `--app`, or expands one version in full; `dsctl undo <version>` takes back one change (version tokens never contain spaces or require shell quoting).
- `dsctl usage [--days N]` shows how Agents used `dsctl` from the call log.
