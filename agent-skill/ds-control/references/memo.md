# DS Control — Snap Memo and Tidy After Recording

Commands: `dsctl memo`, `dsctl memo notes`, `dsctl memo note`, `dsctl memo tags`, `dsctl memo write`, `dsctl memo versions`, `dsctl memo undo`, `dsctl memo restore`, `dsctl memo tag`, `dsctl memo raise`, `dsctl memo repo`, `dsctl memo remove`, `dsctl memo folder`, `dsctl memo tidy`.

## Snap Memo notes

Snap Memo (随手记) notes are Markdown files in the user's notes folder: what they said into the controller, transcribed, or typed. Only the running App reads them; without it `dsctl` replies `NEEDS_APP`. A note is named by the id in its header (`20261127-210512`, its recording's), a file without one by its file name. The command word comes before the note.

- Look: `dsctl memo` (the folder, where notes can be raised, the tags, the newest notes), `dsctl memo notes [word] [--tag T]`, `dsctl memo note <note>` (the whole text, the files it links, and when it last changed), `dsctl memo tags`.
- Write: read the note first, put the whole new text in a file or on standard input, and give back the time `memo note` showed: `dsctl memo write <note> --file <file|-> --unchanged-since <time> [--title T] [--tags a,b]`. If the user changed the note after you read it, the write is refused: read it again and make the change on what it says now.
- Keep the links. `![](图片/…)` and `[…](附件/…)` point at files in the notes folder, and leaving one out moves that file to the Trash, so such a write is refused unless `--drop <link>` names it. Drop a link only when the user asks.
- Every change keeps what the note said before as a version: `dsctl memo versions <note>`, `dsctl memo undo <note>` (back one change), `dsctl memo restore <note> <version>`.
- Tags: `dsctl memo tag add|remove <tag> --note <note>`. `dsctl memo tag rename <tag> <new name>` and `dsctl memo tag remove <tag>` change every note that has it.
- Raise an issue only when the user asks: `dsctl memo raise <note> --to <repository>`, through the user's own `gh` / `glab` sign-in. It cannot be taken back from here, and the built-in repository goes to DS Control's maintainer. `dsctl memo repo add <link>` adds a repository; when `gh` or `glab` is not signed in, the reply gives the command the user runs.
- Only when the user asks: `dsctl memo remove <note>` (to the Trash, with its recording), `dsctl memo folder <path>` (where notes are kept; the notes in the old folder stay there).
- Recording is the user's.

## Tidy after recording

When the user has turned it on, DS Control starts an Agent after each recording to tidy that note. A note waiting to be raised as an issue is raised once tidied.

- `dsctl memo tidy` says whether it is on, with which Agent, model, reasoning effort and instructions, which Agents (and models/efforts) can tidy here and why not, and the notes waiting or not tidied.
- `dsctl memo tidy off` turns it off at once. Turning it on and choosing the Agent are the user's, confirmed on the controller (`dsctl human-only memo-tidy`).
- `dsctl memo tidy model <model|default>` and `dsctl memo tidy effort <level|default>` choose a model (such as `haiku` for Claude Code, `gpt-6-luna` for Codex or `deepseek-flash` for DeepSeek Harness) and reasoning effort (`low`, `medium`, `high`, `xhigh`, `max`, …) within the chosen Agent, or reset them to the Agent's default. Unsupported models or effort levels are refused explicitly rather than silently ignored.
- `dsctl memo tidy instructions <text>|none` (or `--file <file|->`) sets what the Agent is told after the fixed steps. `dsctl memo tidy retry` tidies the notes that failed again.
- The tidy job itself runs as `<agent>-tidy` and may only read and write the note it was started for. If you are that job, the prompt tells you the note and the steps.
