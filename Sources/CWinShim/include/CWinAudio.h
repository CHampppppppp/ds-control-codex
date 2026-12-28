// The controller's four-channel USB output (XP-209; measured in prototype F): WASAPI is COM,
// and the thread that feeds a stream has to be the program's own. What is played comes from a callback.
#ifndef CWINAUDIO_H
#define CWINAUDIO_H

#include <stdint.h>

/// On the audio thread, every 10 ms: `frames` of 32-bit float at 48 kHz, one buffer for each of the four channels, zeroed.
/// Must not wait for anything. 0: nothing sounds any more and the stream may end.
typedef int (*ds5_audio_fill)(void *context, uint32_t frames, float *const channels[4]);
typedef struct ds5_audio_out ds5_audio_out;

/// `path` NULL: the system's own output, one channel (`channels[0]`). Otherwise opens and starts the output on the same physical device as the HID interface at `path` (its container). NULL and
/// `*error` (an HRESULT; E_NOTFOUND: that device has no such output). About 30 ms.
ds5_audio_out *ds5_audio_open(const uint16_t *path, ds5_audio_fill fill, void *context, uint32_t *error);
/// One channel (`channels[0]`) on the playback device `device` (an endpoint id, `ds5_outputs`); NULL and `*error` when it is not there.
ds5_audio_out *ds5_audio_open_device(const uint16_t *device, ds5_audio_fill fill, void *context, uint32_t *error);
/// 0 once the stream has ended: the device went, or `fill` said so.
int ds5_audio_running(ds5_audio_out *out);
/// Ends it and waits for the thread: `fill` is not called after this returns. Not from inside `fill`.
void ds5_audio_close(ds5_audio_out *out);

/// On the audio thread, every 10 ms or so: `frames` of 16-bit mono at the rate asked for. Must not wait for anything.
typedef void (*ds5_audio_take)(void *context, const int16_t *samples, uint32_t frames);
typedef struct ds5_audio_in ds5_audio_in;

/// Records `device` (an endpoint id; NULL: the system's default input); `loopback`: what the system's output plays instead (tests). NULL and `*error`:
/// E_NOTFOUND without an input, E_ACCESSDENIED when the user keeps programs from the microphone.
ds5_audio_in *ds5_audio_record(uint32_t rate, int loopback, const uint16_t *device, ds5_audio_take take, void *context, uint32_t *error);
/// 0 once the input is gone.
int ds5_audio_recording(ds5_audio_in *in);
/// Ends it and waits for the thread. Not from inside `take`.
void ds5_audio_record_close(ds5_audio_in *in);

#endif
