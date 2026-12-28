// See include/CWinAudio.h.
#define COBJMACROS
#include <initguid.h>
#include <windows.h>
#include <audioclient.h>
#include <avrt.h>
#include <cfgmgr32.h>
#include <devpkey.h>
#include <ksmedia.h>
#include <mmdeviceapi.h>
#include "CWinAudio.h"

// The headers only declare these; no import library of the SDK has them.
DEFINE_GUID(CLSID_MMDeviceEnumerator, 0xBCDE0395, 0xE52F, 0x467C, 0x8E, 0x3D, 0xC4, 0x57, 0x92, 0x91, 0x69, 0x2E);
DEFINE_GUID(IID_IMMDeviceEnumerator, 0xA95664D2, 0x9614, 0x4F35, 0xA7, 0x46, 0xDE, 0x8D, 0xB6, 0x36, 0x17, 0xE6);
DEFINE_GUID(IID_IAudioClient, 0x1CB9AD4C, 0xDBFA, 0x4C32, 0xB1, 0x78, 0xC2, 0xF5, 0x68, 0xA7, 0x03, 0xB2);
DEFINE_GUID(IID_IAudioRenderClient, 0xF294ACFC, 0x3146, 0x4483, 0xA7, 0xBF, 0xAD, 0xDC, 0xA7, 0xC2, 0x60, 0xE2);
DEFINE_GUID(IID_IAudioCaptureClient, 0xC8ADBD64, 0xE71E, 0x48A0, 0xA4, 0xDE, 0x18, 0x5C, 0x39, 0x5C, 0xD3, 0x17);
DEFINE_GUID(float_samples, 0x00000003, 0x0000, 0x0010, 0x80, 0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71);

#define E_NOTFOUND_ ((HRESULT)0x80070490)

struct ds5_audio_out {
    GUID container;             // of the controller; not used with one channel, which goes to the system's own output
    const wchar_t *device;      // with one channel: this endpoint instead of the system's own output; read before the start is over
    WORD channels;
    ds5_audio_fill fill;
    void *context;
    HANDLE thread, started, stop, wake;
    HRESULT result;             // of the start, until `started`
    volatile LONG running;
};

static int container_of(const wchar_t *path, GUID *container) {
    wchar_t instance[MAX_DEVICE_ID_LEN];
    ULONG size = sizeof instance;
    DEVPROPTYPE type;
    DEVINST node;
    if (CM_Get_Device_Interface_PropertyW(path, &DEVPKEY_Device_InstanceId, &type, (PBYTE)instance, &size, 0) != CR_SUCCESS) return 0;
    if (CM_Locate_DevNodeW(&node, instance, CM_LOCATE_DEVNODE_NORMAL) != CR_SUCCESS) return 0;
    size = sizeof *container;
    return CM_Get_DevNode_PropertyW(node, &DEVPKEY_Device_ContainerId, &type, (PBYTE)container, &size, 0) == CR_SUCCESS;
}

static IMMDevice *endpoint_on(const GUID *container) {
    IMMDeviceEnumerator *all = NULL;
    IMMDeviceCollection *active = NULL;
    IMMDevice *found = NULL;
    UINT count = 0;
    if (SUCCEEDED(CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&all))
        && SUCCEEDED(IMMDeviceEnumerator_EnumAudioEndpoints(all, eRender, DEVICE_STATE_ACTIVE, &active))) IMMDeviceCollection_GetCount(active, &count);
    for (UINT i = 0; i < count && !found; i++) {
        IMMDevice *device = NULL;
        IPropertyStore *store = NULL;
        PROPVARIANT value;
        PropVariantInit(&value);
        if (FAILED(IMMDeviceCollection_Item(active, i, &device))) continue;
        if (SUCCEEDED(IMMDevice_OpenPropertyStore(device, STGM_READ, &store))) {
            if (SUCCEEDED(IPropertyStore_GetValue(store, (const PROPERTYKEY *)&DEVPKEY_Device_ContainerId, &value)) && value.vt == VT_CLSID && IsEqualGUID(value.puuid, container)) found = device;
            PropVariantClear(&value);
            IPropertyStore_Release(store);
        }
        if (!found) IMMDevice_Release(device);
    }
    if (active) IMMDeviceCollection_Release(active);
    if (all) IMMDeviceEnumerator_Release(all);
    return found;
}

static HRESULT system_endpoint(EDataFlow flow, IMMDevice **device) {
    IMMDeviceEnumerator *all = NULL;
    HRESULT result = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&all);
    if (FAILED(result)) return result;
    result = IMMDeviceEnumerator_GetDefaultAudioEndpoint(all, flow, eConsole, device);
    IMMDeviceEnumerator_Release(all);
    return result;
}

static HRESULT endpoint_named(const wchar_t *id, IMMDevice **device) {
    IMMDeviceEnumerator *all = NULL;
    HRESULT result = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&all);
    if (FAILED(result)) return result;
    result = IMMDeviceEnumerator_GetDevice(all, id, device);
    IMMDeviceEnumerator_Release(all);
    return result;
}

static HRESULT open_stream(ds5_audio_out *out, IAudioClient **client, IAudioRenderClient **render, UINT32 *size) {
    IMMDevice *device = NULL;
    if (out->device) endpoint_named(out->device, &device); else if (out->channels == 1) system_endpoint(eRender, &device); else device = endpoint_on(&out->container);
    if (!device) return E_NOTFOUND_;
    HRESULT result = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)client);
    IMMDevice_Release(device);
    if (FAILED(result)) return result;
    // The mix format is what the device has; ours differs at most in the rate, which the engine then converts.
    WAVEFORMATEX *mix = NULL;
    if (FAILED(result = IAudioClient_GetMixFormat(*client, &mix))) return result;
    WORD channels = mix->nChannels;
    CoTaskMemFree(mix);
    if (channels < out->channels) return AUDCLNT_E_UNSUPPORTED_FORMAT;
    WAVEFORMATEXTENSIBLE format;
    ZeroMemory(&format, sizeof format);
    format.Format.wFormatTag = WAVE_FORMAT_EXTENSIBLE;
    format.Format.nChannels = out->channels;
    format.Format.nSamplesPerSec = 48000;
    format.Format.wBitsPerSample = 32;
    format.Format.nBlockAlign = out->channels * 4;
    format.Format.nAvgBytesPerSec = 48000 * format.Format.nBlockAlign;
    format.Format.cbSize = sizeof format - sizeof format.Format;
    format.Samples.wValidBitsPerSample = 32;
    format.dwChannelMask = out->channels == 1 ? KSAUDIO_SPEAKER_MONO : KSAUDIO_SPEAKER_QUAD;
    format.SubFormat = float_samples;
    // NOPERSIST: a volume someone once set for this program in the mixer does not come back with it.
    DWORD flags = AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_NOPERSIST | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
    if (FAILED(result = IAudioClient_Initialize(*client, AUDCLNT_SHAREMODE_SHARED, flags, 0, 0, &format.Format, NULL))) return result;
    if (FAILED(result = IAudioClient_GetBufferSize(*client, size))) return result;
    if (FAILED(result = IAudioClient_SetEventHandle(*client, out->wake))) return result;
    return IAudioClient_GetService(*client, &IID_IAudioRenderClient, (void **)render);
}

/// Fills what the device has room for. 0 when the stream is over.
static int feed(ds5_audio_out *out, IAudioClient *client, IAudioRenderClient *render, UINT32 size, float *scratch) {
    UINT32 queued = 0;
    BYTE *into = NULL;
    if (FAILED(IAudioClient_GetCurrentPadding(client, &queued))) return 0;
    UINT32 frames = size - queued;
    if (frames == 0) return 1;
    if (FAILED(IAudioRenderClient_GetBuffer(render, frames, &into))) return 0;
    ZeroMemory(scratch, (SIZE_T)size * 4 * sizeof(float));
    float *channels[4] = { scratch, scratch + size, scratch + size * 2, scratch + size * 3 };
    int more = out->fill(out->context, frames, channels);
    float *samples = (float *)into;
    for (UINT32 i = 0; i < frames; i++) for (int c = 0; c < out->channels; c++) samples[i * out->channels + c] = channels[c][i];
    return SUCCEEDED(IAudioRenderClient_ReleaseBuffer(render, frames, 0)) && more;
}

static DWORD WINAPI play(LPVOID context) {
    ds5_audio_out *out = context;
    IAudioClient *client = NULL;
    IAudioRenderClient *render = NULL;
    UINT32 size = 0;
    float *scratch = NULL;
    HRESULT com = CoInitializeEx(NULL, COINIT_MULTITHREADED), result = open_stream(out, &client, &render, &size);
    if (SUCCEEDED(result) && !(scratch = malloc((size_t)size * 4 * sizeof(float)))) result = E_OUTOFMEMORY;
    int going = SUCCEEDED(result) && feed(out, client, render, size, scratch);
    if (SUCCEEDED(result)) result = IAudioClient_Start(client);
    out->result = result;
    going = going && SUCCEEDED(result);
    InterlockedExchange(&out->running, going);
    SetEvent(out->started);
    if (going) {
        DWORD index = 0;
        HANDLE task = AvSetMmThreadCharacteristicsW(L"Pro Audio", &index);
        HANDLE both[2] = { out->stop, out->wake };
        // A device that stops asking is gone too, whatever it says.
        while (going && WaitForMultipleObjects(2, both, FALSE, 2000) == WAIT_OBJECT_0 + 1) going = feed(out, client, render, size, scratch);
        IAudioClient_Stop(client);
        if (task) AvRevertMmThreadCharacteristics(task);
    }
    InterlockedExchange(&out->running, 0);
    free(scratch);
    if (render) IAudioRenderClient_Release(render);
    if (client) IAudioClient_Release(client);
    if (SUCCEEDED(com)) CoUninitialize();
    return 0;
}

static ds5_audio_out *open_output(const uint16_t *path, const uint16_t *device, ds5_audio_fill fill, void *context, uint32_t *error) {
    ds5_audio_out *out = calloc(1, sizeof *out);
    *error = (uint32_t)E_OUTOFMEMORY;
    if (!out) return NULL;
    out->device = (const wchar_t *)device;
    out->channels = path ? 4 : 1;
    if (path && !container_of((const wchar_t *)path, &out->container)) { *error = (uint32_t)E_NOTFOUND_; free(out); return NULL; }
    out->fill = fill;
    out->context = context;
    out->started = CreateEventW(NULL, TRUE, FALSE, NULL);
    out->stop = CreateEventW(NULL, TRUE, FALSE, NULL);
    out->wake = CreateEventW(NULL, FALSE, FALSE, NULL);
    out->thread = CreateThread(NULL, 0, play, out, 0, NULL);
    if (out->thread) WaitForSingleObject(out->started, INFINITE); else out->result = HRESULT_FROM_WIN32(GetLastError());
    *error = (uint32_t)out->result;
    if (out->thread && SUCCEEDED(out->result)) return out;
    ds5_audio_close(out);
    return NULL;
}

ds5_audio_out *ds5_audio_open(const uint16_t *path, ds5_audio_fill fill, void *context, uint32_t *error) { return open_output(path, NULL, fill, context, error); }
ds5_audio_out *ds5_audio_open_device(const uint16_t *device, ds5_audio_fill fill, void *context, uint32_t *error) { return open_output(NULL, device, fill, context, error); }

int ds5_audio_running(ds5_audio_out *out) { return out->running != 0; }

void ds5_audio_close(ds5_audio_out *out) {
    if (out->thread) { SetEvent(out->stop); WaitForSingleObject(out->thread, INFINITE); CloseHandle(out->thread); }
    CloseHandle(out->started); CloseHandle(out->stop); CloseHandle(out->wake);
    free(out);
}

// ---- recording

struct ds5_audio_in {
    uint32_t rate;
    int loopback;
    const wchar_t *device;
    ds5_audio_take take;
    void *context;
    HANDLE thread, started, stop, wake;
    HRESULT result;
    volatile LONG running;
};

static HRESULT open_input(ds5_audio_in *in, IAudioClient **client, IAudioCaptureClient **capture) {
    IMMDevice *device = NULL;
    HRESULT result;
    if (in->device) {
        IMMDeviceEnumerator *all = NULL;
        result = CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&all);
        if (SUCCEEDED(result)) { result = IMMDeviceEnumerator_GetDevice(all, in->device, &device); IMMDeviceEnumerator_Release(all); }
    } else result = system_endpoint(in->loopback ? eRender : eCapture, &device);
    if (FAILED(result)) return result;
    result = IMMDevice_Activate(device, &IID_IAudioClient, CLSCTX_ALL, NULL, (void **)client);
    IMMDevice_Release(device);
    if (FAILED(result)) return result;
    WAVEFORMATEX format = { WAVE_FORMAT_PCM, 1, in->rate, in->rate * 2, 2, 16, 0 };
    DWORD flags = AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_NOPERSIST | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM
        | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY | (in->loopback ? AUDCLNT_STREAMFLAGS_LOOPBACK : 0);
    if (FAILED(result = IAudioClient_Initialize(*client, AUDCLNT_SHAREMODE_SHARED, flags, 0, 0, &format, NULL))) return result;
    if (FAILED(result = IAudioClient_SetEventHandle(*client, in->wake))) return result;
    return IAudioClient_GetService(*client, &IID_IAudioCaptureClient, (void **)capture);
}

/// Takes everything that is there. 0 when the device is gone.
static int drain(ds5_audio_in *in, IAudioCaptureClient *capture) {
    static const int16_t silence[480];
    for (;;) {
        BYTE *samples = NULL;
        UINT32 frames = 0;
        DWORD flags = 0;
        HRESULT result = IAudioCaptureClient_GetBuffer(capture, &samples, &frames, &flags, NULL, NULL);
        if (result == AUDCLNT_S_BUFFER_EMPTY) return 1;
        if (FAILED(result)) return 0;
        // A silent packet's bytes mean nothing.
        if (flags & AUDCLNT_BUFFERFLAGS_SILENT) {
            for (UINT32 left = frames; left; ) { UINT32 part = min(left, 480); in->take(in->context, silence, part); left -= part; }
        } else in->take(in->context, (const int16_t *)samples, frames);
        if (FAILED(IAudioCaptureClient_ReleaseBuffer(capture, frames))) return 0;
    }
}

static DWORD WINAPI record(LPVOID context) {
    ds5_audio_in *in = context;
    IAudioClient *client = NULL;
    IAudioCaptureClient *capture = NULL;
    HRESULT com = CoInitializeEx(NULL, COINIT_MULTITHREADED), result = open_input(in, &client, &capture);
    if (SUCCEEDED(result)) result = IAudioClient_Start(client);
    in->result = result;
    InterlockedExchange(&in->running, SUCCEEDED(result));
    SetEvent(in->started);
    if (SUCCEEDED(result)) {
        DWORD index = 0;
        HANDLE task = AvSetMmThreadCharacteristicsW(L"Audio", &index);
        HANDLE both[2] = { in->stop, in->wake };
        // An input that sends nothing for this long is gone, whatever it says.
        while (WaitForMultipleObjects(2, both, FALSE, 3000) == WAIT_OBJECT_0 + 1 && drain(in, capture)) {}
        IAudioClient_Stop(client);
        if (task) AvRevertMmThreadCharacteristics(task);
    }
    InterlockedExchange(&in->running, 0);
    if (capture) IAudioCaptureClient_Release(capture);
    if (client) IAudioClient_Release(client);
    if (SUCCEEDED(com)) CoUninitialize();
    return 0;
}

ds5_audio_in *ds5_audio_record(uint32_t rate, int loopback, const uint16_t *device, ds5_audio_take take, void *context, uint32_t *error) {
    ds5_audio_in *in = calloc(1, sizeof *in);
    *error = (uint32_t)E_OUTOFMEMORY;
    if (!in) return NULL;
    in->rate = rate;
    in->loopback = loopback;
    in->device = (const wchar_t *)device;       // read before this returns
    in->take = take;
    in->context = context;
    in->started = CreateEventW(NULL, TRUE, FALSE, NULL);
    in->stop = CreateEventW(NULL, TRUE, FALSE, NULL);
    in->wake = CreateEventW(NULL, FALSE, FALSE, NULL);
    in->thread = CreateThread(NULL, 0, record, in, 0, NULL);
    if (in->thread) WaitForSingleObject(in->started, INFINITE); else in->result = HRESULT_FROM_WIN32(GetLastError());
    *error = (uint32_t)in->result;
    if (in->thread && SUCCEEDED(in->result)) return in;
    ds5_audio_record_close(in);
    return NULL;
}

int ds5_audio_recording(ds5_audio_in *in) { return in->running != 0; }

void ds5_audio_record_close(ds5_audio_in *in) {
    if (in->thread) { SetEvent(in->stop); WaitForSingleObject(in->thread, INFINITE); CloseHandle(in->thread); }
    CloseHandle(in->started); CloseHandle(in->stop); CloseHandle(in->wake);
    free(in);
}
