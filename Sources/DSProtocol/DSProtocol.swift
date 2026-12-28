// DSProtocol: the DualSense byte protocol.
//
// Here since XP-107: CRC-32, the Bluetooth report with its audio packets and composer, which input report is which,
// the link names. Decoding the state block and building the USB output report are VoiceCoil's `InputReport` and
// `OutputReport` (they were portable before this module existed and the audio helper builds them too).
