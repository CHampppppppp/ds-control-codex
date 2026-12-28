# The DS Control Blueprint

[简体中文](ROADMAP.zh-Hans.md)

Where we want to go, what we are working on, and where we would love your help.

## What we want to become

**The best Vibe Coding partner there is, and one that is comfortable and good for you.**

Agents keep getting more capable, yet we still sit the way we always have: back bent, eyes on the screen, hands on the keyboard. We want another way to work. On the sofa, on your feet, walking around the room. You think and decide, the Agent does the work, and the controller carries the conversation between you.

Picture an afternoon:

> You lean by the window and say an idea out loud. Your Agent gets going. You leave the screen and fetch some water.
>
> The controller taps your palm, and AIDA speaks from its little speaker: "Tests pass. One thing needs your call." You hold the touchpad, answer in a sentence, and it carries on.
>
> A friend in the next room calls over the walkie-talkie: "Come look at this." One press, and you are on another computer.
>
> After an hour in the chair, the controller leads you through a shoulder stretch, with a tap each time you get there. Then a one-minute game, and back to work.

Some of this works today. The rest is what this blueprint is for.

### What we believe

- **Health comes first.** You should end the day feeling better than you would at a keyboard. Reminders, stretching and moving about are part of the product, not extras.
- **You can follow without looking.** Haptics, triggers, light and sound are a language. What your hands can be told does not need a pop-up.
- **The Agent acts, you decide.** It will be able to do more and more. The decision stays in your hands, and you can always stop it.
- **It belongs to everyone.** Free, open source, and usable by people who do not code.

## Roadmap

There are no dates, because this is a spare-time project. The order will change with what people tell us.

### Now

- **Make Windows as solid as the Mac.** The Windows version is newer and needs more time on real hardware.
- **Fix the small things we know about.** A few full-screen programs cover our floating windows; the preview of a very long text an Agent wants to insert does not fit; the virtual keyboard can cover an input method's candidates.

### Next

- **Hop straight there.** With several computers, pick the one you want instead of stepping through them, and feel in your hands which one you are on.
- **More Agent harnesses.** Four can run AIDA and tidy memos today: Claude Code, Codex, DeepSeek Harness, and ZCode on a Mac. We plan to add many more, among them Kimi Code, Hermes Agent, OpenClaw and Antigravity.
- **More reminder sounds.** A set of light, playful sounds that anyone may share.
- **A complete user guide in English.**
- **A smoother install on Windows.** Apply to have the download signed, so the system warns you less.

### Bold ideas

None of these has been started, but none starts from zero either. Each one says what is already there and what is missing.

#### 🎙 Walkie-talkie

Hold to talk, and your voice comes out of a friend's controller on the same local network. No call to place, no window to find, just like the walkie-talkies you had as a kid.

- **Already there**: Hop links computers over an encrypted connection. It carries microphone sound, and can play sound on the controller at the other end.
- **Missing**: a way to connect to *someone else*. Today's passphrase is for your own computers, and whoever is connected can control them. Talking to a friend should share your voice and never your computer.

#### 🗣 Agents that speak

AIDA, or your own Agent, tells you through the controller's speaker that it is done, stuck, or needs a decision. One step further, a real-time voice model lets you simply talk with it, controller in hand.

- **Already there**: spoken reminders play on the controller's speaker, over USB and Bluetooth, and after you Hop to another computer.
- **Missing**: today it only plays sounds made in advance. We need to turn what the Agent writes into speech on the spot, let you choose a local model or an online service, and let you hush it at any time.

#### 🤸 A controller that gets you moving

The controller can feel how it is turned and swung. So it can lead a stretch, keep the count, or become a one-minute motion game. A reminder to get up stops being a sentence and becomes a real break.

- **Already there**: drawing in the air and rolling dice in the Lab both use the controller's motion sensing, and there are reminders to get up.
- **Missing**: designing the movements and recognizing them. The controller knows what your hand does and cannot see your posture, so we will start with simple, safe movements. This is not medical advice.

#### 🌬 Breathe with it

Close your eyes and hold the controller in both hands. The haptics slowly swell in your palms, and you breathe in deeply. A pause. They slowly ebb away, and you let a long breath out. For a few minutes there is nothing to look at and nothing to count. Your hands tell you what comes next.

- **Quiet mode**: touch only. Breathing in, holding and breathing out each feel different, so you can tell them apart with your eyes closed. There is no voice, and the person beside you will not know you are taking a break.
- **Guided mode**: the speaker keeps you company in a soft voice, "breathe in… and slowly out…". Good for a first try, or when you are alone.
- **Light to lead you in**: at the start, the light brightens and dims with the breath so you can see the rhythm. Once your eyes close, your hands take over.
- **At your own pace**: the speed of the breath, the length of the session and the strength of the haptics are yours to set, and you can stop at any time.
- **Already there**: finely controlled voice-coil haptics, lights you can customize, and a speaker that can play a voice.
- **Missing**: a touch that truly relaxes. A swell that lasts several seconds is nothing like a crisp click, and has to be tuned over and over on a real controller. It also needs well-designed breathing rhythms and a guiding voice. This is for relaxing, not medical advice.

#### ✨ Your bold idea

This list should not stop at what we can imagine. What else could you do with a controller that can speak, listen, vibrate, glow and feel motion? The bolder the better. You do not need to write code or know how it would work. A sentence, a sketch or a short description is enough: [send it to us](https://github.com/Lunar13737/ds-control/issues/new/choose).

### Yours to build

- **Linux.** We have no plans to do it ourselves for now, and would be delighted if someone did. Most of what the app does lives in shared Swift code, with the system-specific parts kept separate; that is how Windows was added. Please open an issue before you start, so we can work out together where to begin.
- **Any of the bold ideas above.** Pick one and tell us how you would design it, or build it.

### Not planned

- **Other controllers.** We support the DualSense and the DualSense Edge only. Much of DS Control relies on their touchpad, trigger resistance, fine haptics and speaker. With another controller it would be a different product.
- **A paid version.** DS Control stays open source, and the software itself is free. If a feature uses someone else's paid service, such as an online voice model, you pay that service directly, and whether to use it is up to you.
- **An Agent that goes around you.** Where an action needs your approval, we will not skip you to be faster.

## Join in

- Have an idea, or want to take something on? [Open an issue](https://github.com/Lunar13737/ds-control/issues/new/choose) and tell us about the moment you wanted it.
- Ready to write code? Start with [CONTRIBUTING.md](CONTRIBUTING.md).
- You can help without code: use it on your computer and tell us where it feels wrong. For this project that matters as much as code.
