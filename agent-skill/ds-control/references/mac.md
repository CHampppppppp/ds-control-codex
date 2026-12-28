# DS Control — This Mac, Games and Typing

Commands: `dsctl handoff`, `dsctl microphones`, `dsctl web`, `dsctl hand-back`, `dsctl set mic-fallback`, `dsctl set dictation-hold-key`, `dsctl set dictation-toggle-key`, `dsctl set return-guard`, `dsctl set slash-text`, `dsctl set at-text`.

## This Mac

Some settings belong to this Mac alone and live outside the configuration. Only the running App can read or change them; without it `dsctl` replies `NEEDS_APP`. They have no versions, so each reply gives the command that puts the old value back.

- Hop (多机切换, formerly two-Mac handoff): `dsctl handoff` says whether it is on, this computer's address, the other computers, which are linked, and if not, why and what to do next. It also says how the controller goes over: the screen edge, and every button bound to `hop` (`other-mac` still reads). `dsctl handoff edge left|right|top|bottom|none` sets this Mac's edge; the other Mac needs the facing edge, and the reply gives that command. `dsctl handoff host <address>...|auto` sets the other computers' addresses: all of them at once (up to 7 besides this one), in the order Hop visits them. `dsctl handoff computer <computer>|this [--name <name>|auto] [--symbol <symbol>] [--place <place>]` sets what a computer is called, its symbol and its place on the wheel of computers; the order is clockwise from this one. With several linked, one press goes to the next one, two presses come straight home, and the edge goes to the first. To go to a chosen one, a loadout holds a droplet with the action `computers`: the computers are inside it, where they stand in Settings. `dsctl handoff reconnect` looks for them again.
- Turning Hop on or off is the user's: it is the passphrase, typed in DS Control, the same on every computer. You never see it, and `handoff on` is refused.
- Microphones: `dsctl microphones` lists them, with the controller's and the system input. `dsctl set mic-fallback <name>|none` chooses the one the microphone lock uses while the controller is away.
- Voice input: DS Control presses the voice keys of the user's own input method, so both sides must have the same key. Ask the user which key their input method shows for voice, then set it here: `dsctl set dictation-hold-key <key>` (the touchpad held down) and `dsctl set dictation-toggle-key <keys>` (pressed twice). On Windows write `rightalt`, `rightalt+space`; on a Mac `fn`, `rightoption`. `default` goes back; on Windows that follows Doubao's own setting. `dsctl settings microphone` shows both. Then ask the user to try it.
- The browser extension: `dsctl web` says whether it is connected, in which browsers it is ready, and what opens page picking. Installing it is the user's.

## Games and typing

- Hand the controller back: while a game is in front, DS Control steps aside so the game gets the controller. `dsctl hand-back` lists the apps that decide for themselves and the three rules that decide for the rest. Use `dsctl hand-back set <app> give|keep|auto`: `give` hands it over, `keep` keeps it even if the app looks like a game, and `auto` leaves it to the rules. The rules are settings: `hand-back-steam`, `hand-back-game-category` and `hand-back-steam-path`.
- Return Safety (回车保险): what it sends once armed. `dsctl set return-guard action new-line|keys cmd+return|macro <name>|default [--app A]`. It takes key actions only.
- What `type-slash` and `type-at` type: `dsctl set slash-text //`, `dsctl set at-text ' @'`. Each takes 1–4 ASCII characters.
