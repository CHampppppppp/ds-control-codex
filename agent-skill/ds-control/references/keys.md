# DS Control — Keys, Inputs, Actions, Apps and Macros

Commands: `dsctl keys`, `dsctl key`, `dsctl free`, `dsctl bind`, `dsctl unbind`, `dsctl actions`, `dsctl keyboard`, `dsctl keyboard open|close|lang|type`, `dsctl apps`, `dsctl profile on`, `dsctl profile off`, `dsctl macros`, `dsctl macro`.

## Inputs

One spelling each; replies print the same spellings, so anything a reply shows can be copied into a command.

{{inputs}}

`ps` is the PS button; `touchpad` is the whole pad pressed, `touchpad-left/right` its halves, `touchpad-top-left` … its corners; `ls-up` … pushes a stick a little, `ls-up-full` … all the way; `l2-full` pulls a trigger all the way.

| written | means |
| --- | --- |
| `<input>` | press once |
| `double <input>` | press twice quickly |
| `hold <input>` | hold it |
| `hold <input> for 0.6` | hold it for 0.6 seconds |
| `<input>+<input>` | press together |
| `hold <input> then <input> …` | hold the first, then press the others in turn (`hold l1+l2 then right left`) |

No quotes are needed around a gesture: `dsctl bind hold l1 then r1 keys cmd+t --app "Google Chrome"`.

## Which key does something

"How do I zoom in?", "what is on R3?": look it up, never answer from memory. `dsctl keys <word>` searches every pattern by what it does, in English or in {{uiLanguage}} (`dsctl keys zoom`); `dsctl keys --all` lists every pattern and what each stick does; `dsctl key <input>` is one input. All three take `--app` for the app the user means (`dsctl` names the front one). `dsctl keys` alone shows single presses and only counts the rest, so something missing there is not missing on the controller. When nothing does it, find the function with `dsctl actions <word>` and a place with `dsctl free`, and offer to bind it.

## Actions

| written | does |
| --- | --- |
| `action <name>` | a built-in action (`dsctl actions [word]`) |
| `keys cmd+shift+t` | a keyboard shortcut (key names: `dsctl keyboard`) |
| `type <text>` | types the text |
| `open <url, app or file>` | opens it; an app is its exact name or its id, both from `dsctl apps <word>` (`open 'win:aumid:…'` for a Windows Store app). Search again by maker or id when the name finds nothing: apps get renamed |
| `macro <macro>` | a macro that exists (`dsctl macros`) |
| `loadout <name>` | opens a loadout (装备栏; `wheel <name>` still works) |

Never write a script to open an app: `open` with its id does it. If something can only be done by a script, a `.cmd` in DS Control's own folder runs without a window on Windows, so it starts what the user should see with `start`.

Quote anything with `[`, `]`, `'`, `#`, `~`, spaces or other shell characters: `keys 'cmd+shift+['`.

## Apps

`--app` takes `global`, an app's exact name (`"Google Chrome"`) or its bundle id (`com.google.Chrome`); `dsctl apps <word>` finds them. An app without its own settings uses Global's; `bind` and `set` make its own settings when needed, and `unbind` in an app goes back to Global's.

`dsctl profile off <app>` turns an app's own settings off without deleting them: Global applies there, and `dsctl profile on <app>` brings them back as they were. They can still be read and changed while off; the reply says so.

## Macros

- `dsctl macros` lists every macro (name and ASCII handle) and where it is bound; `dsctl macro <macro>` shows one in full.
- `dsctl macro add <name> <action>` creates a macro (`--name` in {{uiLanguage}}); `dsctl macro rename <macro> <new name>` renames it and updates bindings; `dsctl macro remove <macro>` deletes it and frees what used it.

## The floating keyboard

`dsctl keyboard open` shows the on-screen keyboard under the text field of the app in front (the person sees it and feels
each key); `dsctl keyboard type <text>` opens it if needed and presses each character's key in turn, so the input
method on (Pinyin, say) composes as it would from a real keyboard — the reply says when it is still composing.
`dsctl keyboard lang` presses its 中/EN key (switches the system input source), `dsctl keyboard close` hides it.
It is refused while DS Control's own window has the controller or voice input holds it. `dsctl keyboard` alone still
lists the key names.
