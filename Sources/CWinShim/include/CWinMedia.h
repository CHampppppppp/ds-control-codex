// Sound and picture files, through Media Foundation and the Windows Imaging Component.
#ifndef CWINMEDIA_H
#define CWINMEDIA_H

#include <stdint.h>
#include <wchar.h>

/// The format of the samples that follow, once; then interleaved samples, piece by piece.
typedef void (*ds5_media_format)(void *context, uint32_t rate, uint32_t channels);
typedef void (*ds5_media_samples)(void *context, const float *samples, uint32_t count);
/// Reads a sound file whole, on the calling thread. `rate` and `channels`: what to convert to, 0 for the file's own. 0 or the
/// HRESULT; E_NOTIMPL on a Windows without Media Foundation (the N editions).
int32_t ds5_media_read(const wchar_t *file, uint32_t rate, uint32_t channels, ds5_media_format format, ds5_media_samples samples, void *context);
/// Writes any sound file it reads as AAC, 48 kHz mono, in an MP4 container. 0 or the HRESULT.
int32_t ds5_media_m4a(const wchar_t *from, const wchar_t *to);

typedef void (*ds5_media_bytes)(void *context, const uint8_t *bytes, uint32_t count);
/// A picture in any format this Windows has a codec for (TIFF and BMP always, HEIC with its extension) as PNG. 0 or the HRESULT.
int32_t ds5_picture_png(const uint8_t *bytes, uint32_t count, ds5_media_bytes png, void *context);

#endif
