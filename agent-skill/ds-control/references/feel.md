# DS Control — Feel, Cues, Events and Trigger Effects

Commands: `dsctl feel`, `dsctl cues`, `dsctl cue`, `dsctl materials`, `dsctl material`, `dsctl events`, `dsctl event`, `dsctl trigger effects`, `dsctl trigger rest`, `dsctl trigger use`, `dsctl try feel`, `dsctl try cue`, `dsctl try event`, `dsctl try trigger`.

## Feel

Each function plays a voice-coil feel on the controller when it fires: by default a light tap (actions with a cue of their own, like dictation, play none on top). `dsctl key <input>` shows a feel chosen there, and L2 / R2 at rest.

- `dsctl feel <input> <cue> [--gain 0.8] [--app A]`: that function's feel. `none` makes it silent, `unset` gives the default back, `--gain` alone changes only the strength (0.1 to 1.5, or `80%`).
- `dsctl bind <input> <action> --feel <cue> [--gain G]`: the function and its feel in one write.
- `dsctl try feel <input> [--app A]`: plays it on the controller now (needs the App running). Ask the user how it feels.
- `dsctl trigger rest l2|r2 <effect|off|unset> [--app A]`: what a trigger rests at between uses. An app's own `off` wins over Global's effect; `unset` follows Global again.

A feel belongs to its function: when `bind` or `unbind` changes what an input does, its feel is cleared, and the reply says so. Choose the new function's feel again if the user wants one.

## Cues, events and trigger effects

A cue is what the voice coils play; an event is something DS Control does (a loadout opens, a recording starts) and the cue it plays; a trigger effect is the resistance or vibration L2 / R2 give, and a trigger use is a moment DS Control puts one on.

- Look: `dsctl cues [word]`, `dsctl cue <name>` (every control point, and what plays it), `dsctl materials`, `dsctl events [word]`, `dsctl event <event>`, `dsctl trigger effects [word]`, `dsctl trigger effect <name>` (the force in each of the 10 zones; `--json` also has the bytes sent), `dsctl trigger uses`.
- Built-in cues and effects are not changed: copy one first (`dsctl cue add my-tick --like tick`, `dsctl trigger effect add my-wall --like confirm-wall`), change the copy, then give it to an event, a function or a use.
- Write an effect by what it does (`dsctl trigger effect add my-wall weapon start 3 end 6 strength 8`), not by bytes. `raw` (11 hexadecimal bytes) is only for bytes copied from elsewhere: when one of the named types sends the same bytes, DS Control saves it as that type, and the reply says which.
- Change by a word: `dsctl cue change <cue> softer|stronger|shorter|longer|lower|higher|smoother|grainier`, `dsctl trigger effect change <effect> firmer|softer|earlier|later`. Or set points exactly: `dsctl cue set <cue> amp 0:0 4:1 120:0 --layer 1` (times in ms), `dsctl trigger effect set <effect> strength 6`. The reply says what moved, before → after.
- Who plays what: `dsctl event set <event> <cue>|on|off|unset [--gain G]`, `dsctl trigger use <use> <effect>|default`.
- A cue or an effect in use cannot be removed; the refusal lists who uses it. `rename` takes its users along.
- Files: `dsctl cue export <cue> > f.json` and `dsctl cue add <name> --file f.json` (`--file -` reads standard input); the same for `trigger effect`. `--file` does not work inside `apply`.
- Try before saving: `dsctl try cue <cue> [change softer | set …]`, `dsctl try event <event> [<cue>]`, `dsctl try trigger <effect> [l2|r2] [change firmer | set …] [--for 8s]`. Nothing is saved: the reply gives the command that keeps it. Ask the user to feel it (for a trigger: to pull it), then save or change again.
