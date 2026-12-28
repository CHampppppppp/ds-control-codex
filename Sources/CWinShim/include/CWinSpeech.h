// Speech to text with the recognizer Windows brings (SAPI 5).
#ifndef CWINSPEECH_H
#define CWINSPEECH_H

#include <stdint.h>
#include <wchar.h>

/// One piece of what was said, in order, and how far in the file it ends (100 ns). 0 ends the work.
typedef int (*ds5_heard)(void *context, const wchar_t *text, uint64_t until);

/// 1 when a recognizer for `language` (a LANGID) is installed. Any thread.
int ds5_speech_has(uint16_t language);
/// Listens to a WAV file to its end, on the calling thread. 0 when done or ended, 1 when there is no recognizer for
/// `language`, otherwise the HRESULT.
int32_t ds5_speech_file(const wchar_t *file, uint16_t language, ds5_heard heard, void *context);

/// Text to speech with the voices Windows brings (XP-304: the Agent's spoken guidance). One thread only, the same
/// one for every call (it keeps the voice). Reads `text` aloud, replacing what was being read; a voice for
/// `language` when one is installed, the default voice otherwise; `volume` 0 to 100. 0 or the HRESULT.
int32_t ds5_voice_speak(const wchar_t *text, uint16_t language, uint16_t volume);
void ds5_voice_stop(void);
/// 1 while it reads aloud (or is about to).
int ds5_voice_speaking(void);

#endif
