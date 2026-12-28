// See include/CWinMedia.h. Media Foundation is loaded when it is first needed: the N editions of Windows do not have it, and
// a program linked to it would not start there.
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <shlwapi.h>
#include <wincodec.h>
#include "CWinMedia.h"

#define FIRST_AUDIO ((DWORD)MF_SOURCE_READER_FIRST_AUDIO_STREAM)

static struct {
    HRESULT (STDAPICALLTYPE *startup)(ULONG, DWORD);
    HRESULT (STDAPICALLTYPE *type)(IMFMediaType **);
    HRESULT (STDAPICALLTYPE *reader)(LPCWSTR, IMFAttributes *, IMFSourceReader **);
    HRESULT (STDAPICALLTYPE *writer)(LPCWSTR, IMFByteStream *, IMFAttributes *, IMFSinkWriter **);
    HRESULT ready;
} mf;
static INIT_ONCE once = INIT_ONCE_STATIC_INIT;

static BOOL CALLBACK load(PINIT_ONCE flag, PVOID parameter, PVOID *context) {
    HMODULE platform = LoadLibraryExW(L"mfplat.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    HMODULE files = LoadLibraryExW(L"mfreadwrite.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
    mf.ready = E_NOTIMPL;
    if (!platform || !files) return TRUE;
    mf.startup = (void *)GetProcAddress(platform, "MFStartup");
    mf.type = (void *)GetProcAddress(platform, "MFCreateMediaType");
    mf.reader = (void *)GetProcAddress(files, "MFCreateSourceReaderFromURL");
    mf.writer = (void *)GetProcAddress(files, "MFCreateSinkWriterFromURL");
    if (mf.startup && mf.type && mf.reader && mf.writer) mf.ready = mf.startup(MF_VERSION, MFSTARTUP_LITE);
    return TRUE;
}

/// 1 when this call has to be undone with CoUninitialize.
static int begin(void) {
    int inited = SUCCEEDED(CoInitializeEx(NULL, COINIT_MULTITHREADED));
    InitOnceExecuteOnce(&once, load, NULL, NULL);
    return inited;
}

/// `file` with its first sound, as `subtype` samples of `bits`; `rate` and `channels` 0: the file's own.
static HRESULT opened(const wchar_t *file, const GUID *subtype, uint32_t bits, uint32_t rate, uint32_t channels, IMFSourceReader **reader) {
    IMFMediaType *type = NULL;
    HRESULT hr = mf.reader(file, NULL, reader);
    if (SUCCEEDED(hr)) hr = IMFSourceReader_SetStreamSelection(*reader, (DWORD)MF_SOURCE_READER_ALL_STREAMS, FALSE);
    if (SUCCEEDED(hr)) hr = IMFSourceReader_SetStreamSelection(*reader, FIRST_AUDIO, TRUE);
    if (SUCCEEDED(hr)) hr = mf.type(&type);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(type, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(type, &MF_MT_SUBTYPE, subtype);
    if (SUCCEEDED(hr) && rate && channels) {
        hr = IMFMediaType_SetUINT32(type, &MF_MT_AUDIO_SAMPLES_PER_SECOND, rate);
        if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(type, &MF_MT_AUDIO_NUM_CHANNELS, channels);
        if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(type, &MF_MT_AUDIO_BITS_PER_SAMPLE, bits);
        if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(type, &MF_MT_AUDIO_BLOCK_ALIGNMENT, channels * bits / 8);
        if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(type, &MF_MT_AUDIO_AVG_BYTES_PER_SECOND, rate * channels * bits / 8);
    }
    if (SUCCEEDED(hr)) hr = IMFSourceReader_SetCurrentMediaType(*reader, FIRST_AUDIO, NULL, type);
    if (type) IMFMediaType_Release(type);
    return hr;
}

int32_t ds5_media_read(const wchar_t *file, uint32_t rate, uint32_t channels, ds5_media_format format, ds5_media_samples samples, void *context) {
    int inited = begin(), told = 0;
    IMFSourceReader *reader = NULL;
    HRESULT hr = mf.ready;
    if (SUCCEEDED(hr)) hr = opened(file, &MFAudioFormat_Float, 32, rate, channels, &reader);
    while (SUCCEEDED(hr)) {
        DWORD flags = 0;
        IMFSample *sample = NULL;
        hr = IMFSourceReader_ReadSample(reader, FIRST_AUDIO, 0, NULL, &flags, NULL, &sample);
        if (SUCCEEDED(hr) && (flags & MF_SOURCE_READERF_ERROR)) hr = E_FAIL;
        // A decoder may say its real format only with the first samples; a change after that is not a file this reads.
        if (SUCCEEDED(hr) && told && (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED)) hr = MF_E_INVALIDMEDIATYPE;
        if (SUCCEEDED(hr) && sample) {
            IMFMediaBuffer *buffer = NULL;
            BYTE *bytes = NULL;
            DWORD length = 0;
            if (!told) {
                IMFMediaType *type = NULL;
                UINT32 real = 0, count = 0;
                hr = IMFSourceReader_GetCurrentMediaType(reader, FIRST_AUDIO, &type);
                if (SUCCEEDED(hr)) hr = IMFMediaType_GetUINT32(type, &MF_MT_AUDIO_SAMPLES_PER_SECOND, &real);
                if (SUCCEEDED(hr)) hr = IMFMediaType_GetUINT32(type, &MF_MT_AUDIO_NUM_CHANNELS, &count);
                if (type) IMFMediaType_Release(type);
                if (SUCCEEDED(hr)) { format(context, real, count); told = 1; }
            }
            if (SUCCEEDED(hr)) hr = IMFSample_ConvertToContiguousBuffer(sample, &buffer);
            if (SUCCEEDED(hr)) hr = IMFMediaBuffer_Lock(buffer, &bytes, NULL, &length);
            if (SUCCEEDED(hr)) { samples(context, (const float *)bytes, length / sizeof(float)); IMFMediaBuffer_Unlock(buffer); }
            if (buffer) IMFMediaBuffer_Release(buffer);
        }
        if (sample) IMFSample_Release(sample);
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    }
    if (SUCCEEDED(hr) && !told) hr = MF_E_END_OF_STREAM;
    if (reader) IMFSourceReader_Release(reader);
    if (inited) CoUninitialize();
    return SUCCEEDED(hr) ? 0 : hr;
}

int32_t ds5_media_m4a(const wchar_t *from, const wchar_t *to) {
    int inited = begin();
    IMFSourceReader *reader = NULL;
    IMFSinkWriter *writer = NULL;
    IMFMediaType *output = NULL, *input = NULL;
    DWORD stream = 0;
    HRESULT hr = mf.ready;
    // The encoder takes 44.1 and 48 kHz only; the reader converts.
    if (SUCCEEDED(hr)) hr = opened(from, &MFAudioFormat_PCM, 16, 48000, 1, &reader);
    if (SUCCEEDED(hr)) hr = mf.writer(to, NULL, NULL, &writer);
    if (SUCCEEDED(hr)) hr = mf.type(&output);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(output, &MF_MT_MAJOR_TYPE, &MFMediaType_Audio);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetGUID(output, &MF_MT_SUBTYPE, &MFAudioFormat_AAC);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(output, &MF_MT_AUDIO_SAMPLES_PER_SECOND, 48000);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(output, &MF_MT_AUDIO_NUM_CHANNELS, 1);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(output, &MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
    if (SUCCEEDED(hr)) hr = IMFMediaType_SetUINT32(output, &MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 12000);   // 96 kb/s, its lowest
    if (SUCCEEDED(hr)) hr = IMFSinkWriter_AddStream(writer, output, &stream);
    if (SUCCEEDED(hr)) hr = IMFSourceReader_GetCurrentMediaType(reader, FIRST_AUDIO, &input);
    if (SUCCEEDED(hr)) hr = IMFSinkWriter_SetInputMediaType(writer, stream, input, NULL);
    if (SUCCEEDED(hr)) hr = IMFSinkWriter_BeginWriting(writer);
    while (SUCCEEDED(hr)) {
        DWORD flags = 0;
        IMFSample *sample = NULL;
        hr = IMFSourceReader_ReadSample(reader, FIRST_AUDIO, 0, NULL, &flags, NULL, &sample);
        if (SUCCEEDED(hr) && (flags & (MF_SOURCE_READERF_ERROR | MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED))) hr = E_FAIL;
        if (SUCCEEDED(hr) && sample) hr = IMFSinkWriter_WriteSample(writer, stream, sample);
        if (sample) IMFSample_Release(sample);
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
    }
    if (SUCCEEDED(hr)) hr = IMFSinkWriter_Finalize(writer);
    if (input) IMFMediaType_Release(input);
    if (output) IMFMediaType_Release(output);
    if (writer) IMFSinkWriter_Release(writer);
    if (reader) IMFSourceReader_Release(reader);
    if (inited) CoUninitialize();
    return SUCCEEDED(hr) ? 0 : hr;
}

int32_t ds5_picture_png(const uint8_t *bytes, uint32_t count, ds5_media_bytes png, void *context) {
    int inited = SUCCEEDED(CoInitializeEx(NULL, COINIT_MULTITHREADED));
    IWICImagingFactory *factory = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *picture = NULL;
    IWICBitmapEncoder *encoder = NULL;
    IWICBitmapFrameEncode *frame = NULL;
    IStream *input = SHCreateMemStream(bytes, count), *output = NULL;
    HRESULT hr = input ? CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER, &IID_IWICImagingFactory, (void **)&factory) : E_OUTOFMEMORY;
    if (SUCCEEDED(hr)) hr = IWICImagingFactory_CreateDecoderFromStream(factory, input, NULL, WICDecodeMetadataCacheOnDemand, &decoder);
    if (SUCCEEDED(hr)) hr = IWICBitmapDecoder_GetFrame(decoder, 0, &picture);
    if (SUCCEEDED(hr)) hr = CreateStreamOnHGlobal(NULL, TRUE, &output);
    if (SUCCEEDED(hr)) hr = IWICImagingFactory_CreateEncoder(factory, &GUID_ContainerFormatPng, NULL, &encoder);
    if (SUCCEEDED(hr)) hr = IWICBitmapEncoder_Initialize(encoder, output, WICBitmapEncoderNoCache);
    if (SUCCEEDED(hr)) hr = IWICBitmapEncoder_CreateNewFrame(encoder, &frame, NULL);
    if (SUCCEEDED(hr)) hr = IWICBitmapFrameEncode_Initialize(frame, NULL);
    if (SUCCEEDED(hr)) hr = IWICBitmapFrameEncode_WriteSource(frame, (IWICBitmapSource *)picture, NULL);
    if (SUCCEEDED(hr)) hr = IWICBitmapFrameEncode_Commit(frame);
    if (SUCCEEDED(hr)) hr = IWICBitmapEncoder_Commit(encoder);
    if (SUCCEEDED(hr)) {
        STATSTG stat;
        HGLOBAL memory = NULL;
        hr = IStream_Stat(output, &stat, STATFLAG_NONAME);
        if (SUCCEEDED(hr)) hr = GetHGlobalFromStream(output, &memory);
        if (SUCCEEDED(hr)) {
            void *data = GlobalLock(memory);
            if (data) { png(context, data, stat.cbSize.LowPart); GlobalUnlock(memory); } else hr = E_OUTOFMEMORY;
        }
    }
    if (frame) IWICBitmapFrameEncode_Release(frame);
    if (encoder) IWICBitmapEncoder_Release(encoder);
    if (picture) IWICBitmapFrameDecode_Release(picture);
    if (decoder) IWICBitmapDecoder_Release(decoder);
    if (factory) IWICImagingFactory_Release(factory);
    if (output) IStream_Release(output);
    if (input) IStream_Release(input);
    if (inited) CoUninitialize();
    return SUCCEEDED(hr) ? 0 : hr;
}
