# DS Control — Light Bar and Player LEDs

Commands: `dsctl light`, `dsctl try light`, `dsctl settings light`.

The light bar shows one look at a time, made of parts taken from the states that are on now. The states have an order (`dsctl light`): `off` (Pad Lock: the pad is locked), `listening-voice`, `macro-hint`, the Agent notices `agent-error` / `agent-approval` / `agent-done`, `listening`, `low-battery`, `forwarding`, `sticks-locked`, and `normal`, which is always on. Of the states that are on, the first that has a colour gives the colour, the first that has an effect gives the effect, and the first that has a player pattern gives the pattern. `inherit` leaves that part to the next state.

- Look: `dsctl light` (every state in order and what it shows), `dsctl light <state> [--app A]` (every part, which numbers its effect uses, and what else decides whether it shows), `dsctl light apps`.
- Change parts: `dsctl light set <state> colour red effect breathe period 2s min 20% max 100%`. The parts are `colour` (`red orange yellow green cyan blue violet magenta white pink amber lime teal sky warm-white`, `#rrggbb` or `inherit`), `effect` (`solid breathe reactive blink inherit`), `period`, `min`, `max`, `curve`, `duty`, `duration` (notices only; `follow` = as long as its cause) and `player` (five 0/1 digits such as `00100`, or `inherit`). `dsctl light set <state> default` gives the state DS Control's own look again.
- By a word: `dsctl light change <state> slower|faster|dimmer|brighter`.
- Order: `dsctl light order <state> above|below <state>`, `… first|last`, `dsctl light order default`. A state below `normal` never shows; the reply says so.
- Agent notices: `dsctl light agent done|approval|error <state>|default` makes that notice show another state's look.
- One app's colour: `dsctl light set normal colour orange --app A` (only `normal`'s colour can be an app's own); `dsctl light set normal default --app A` follows the shared one again.
- See it: `dsctl try light <state> [--for 5s] [set <part> <value>… | change <word>]` shows the look on the controller for a few seconds and saves nothing; the reply gives the command that keeps it. Ask the user whether it looks right.
- What the whole bar shares (on or off, brightness, breathing, the voice light, the player and microphone lights, the low-battery level) are settings: `dsctl settings light`.
