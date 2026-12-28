# DS Control — Reminders and Voices

Commands: `dsctl alarms`, `dsctl alarm`, `dsctl voices`, `dsctl voice import`, `dsctl voice rename`, `dsctl voice remove`, `dsctl try alarm`, `dsctl try voice`.

A reminder (提醒; the commands keep the word `alarm`) is what the controller plays: its cue on the voice coils, then one of its voices on the controller's speaker, and a light if it has one. Each has an id (`stand`, `r3`); commands take the id (or a name only one reminder has).

- Look: `dsctl alarms` (each with when it rings next, and which ring in the same minute), `dsctl alarm <id>` (every part, the next time, and a rule its window never lets ring).
- Add: `dsctl alarm add at 08:00 21:00 --name <name>`, `dsctl alarm add every 45m from 09:00 to 18:00 --name <name> --days weekdays --only-if-used 15m`, `dsctl alarm add battery below 20% --name <name>`, `dsctl alarm add after 25m repeating --name <name>` (a timer: `dsctl alarm timer <id> start|pause|stop`). More: `--voice V --cue C --light L --volume 80% --priority 0-9`. Days are `every-day`, `weekdays`, `weekends` or `mon,wed,fri`.
- Change: `dsctl alarm set <id> <part> <value…>`: a rule (`at …`, `every …`, `battery below …`, `after …`), `window 09:00-18:00|all-day`, `days`, `name`, `voice <v>|none|add|remove|on|off <v>`, `order shuffle|rotate`, `cue`, `light <state>|none`, `volume`, `priority`, `only-if-used 15m|off`. `dsctl alarm on|off|remove <id>`. Every reply says when it rings next; read it back to the user.
- A file whose reminders were never edited runs the four built-in ones; the first change stores them in the file as they are (the reply says so).
- Shared by all: `dsctl set alarm-volume 80%`, `dsctl set alarm-gap 3s`.
- Voices: `dsctl voices` (files and the reminders that use them). Recording with the microphone is the user's; you can make a clip with `say -o /tmp/voice.aiff "…"` (or use any audio file) and `dsctl voice import /tmp/voice.aiff --name <name> [--from 1.5s --to 12s]` (at most 20 seconds; the reply says where the sound is). Then `dsctl alarm set <id> voice add <name>`. `dsctl voice rename <voice> <new name>` takes the reminders along; `dsctl voice remove <voice>` refuses while a reminder uses it.
- Hear it: `dsctl try alarm <id> [--voice V]`, `dsctl try voice <voice>`. Ask the user whether it sounded right.

## Making a new voice

DS Control plays audio files; it does not generate or clone speech, and has no part in how a file was made. When the user wants a new line spoken, or a particular voice, make the file with a tool of the user's own, then import it:

1. Ask what it should say, in which language and in what kind of voice. Keep it to one short sentence: it comes out of the controller's small speaker.
2. Use whatever speech tool this computer already has. If there is none, suggest one and let the user decide before you install or download anything: a local one such as VoiceStudio, another text-to-speech model or service, or the system's own (`say` on a Mac). A local model needs a fairly strong computer; on a weak one use the system's voice, a recording, or any sound file the user has.
3. Save a WAV, `dsctl voice import <file> --name <name>`, `dsctl alarm set <id> voice add <name>`, then `dsctl try voice <name>` and ask whether it sounds right.

A cloned voice, or a clip from a game or a film, is for the user's own controller only. Tell the user once, in a line: not to share, publish or sell it, or pass it off as the real person; whether they may use the source, and the tool's and model's terms, are theirs to check. Never put such a file in a repository, an issue or a shared configuration.
