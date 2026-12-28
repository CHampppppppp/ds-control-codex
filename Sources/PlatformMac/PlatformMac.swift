// PlatformMac (XP-102: the module exists; first code with XP-103: VoiceCoil's two device files, MacAudioDecode,
// MacLocalSocket).
//
// The macOS half of every platform interface: the calls into IOKit, CGEvent, AppKit, WebKit, AX, CoreAudio and Network
// that Sources/ds-pad makes today. It depends on PAL and DSBase, never on the
// configuration or the runtime: what it needs to know arrives in the call.
