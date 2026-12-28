#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objbase.h>
#include <sapi.h>
#include <stdio.h>
#include "CWinSpeech.h"

static HRESULT recognizer_for(uint16_t language, ISpObjectToken **token) {
    ISpObjectTokenCategory *category = NULL;
    IEnumSpObjectTokens *found = NULL;
    wchar_t wanted[32];
    ULONG count = 0;
    *token = NULL;
    swprintf(wanted, 32, L"Language=%x", language);
    HRESULT result = CoCreateInstance(&CLSID_SpObjectTokenCategory, NULL, CLSCTX_ALL, &IID_ISpObjectTokenCategory, (void **)&category);
    if (SUCCEEDED(result)) result = ISpObjectTokenCategory_SetId(category, SPCAT_RECOGNIZERS, FALSE);
    if (SUCCEEDED(result)) result = ISpObjectTokenCategory_EnumTokens(category, wanted, NULL, &found);
    if (SUCCEEDED(result) && found && IEnumSpObjectTokens_Next(found, 1, token, &count) != S_OK) *token = NULL;
    if (found) IEnumSpObjectTokens_Release(found);
    if (category) ISpObjectTokenCategory_Release(category);
    return result;
}

int ds5_speech_has(uint16_t language) {
    HRESULT com = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    ISpObjectToken *token = NULL;
    recognizer_for(language, &token);
    int has = token != NULL;
    if (token) ISpObjectToken_Release(token);
    if (SUCCEEDED(com)) CoUninitialize();
    return has;
}

/// Takes what is waiting; 1 at the end of the file, or when the listener has had enough.
static int take(ISpRecoContext *context, ds5_heard heard, void *with) {
    SPEVENT event;
    ULONG count = 0;
    int ended = 0;
    while (ISpRecoContext_GetEvents(context, 1, &event, &count) == S_OK && count == 1) {
        if (event.eEventId == SPEI_END_SR_STREAM) ended = 1;
        if (event.eEventId == SPEI_RECOGNITION && event.lParam) {
            ISpRecoResult *result = (ISpRecoResult *)event.lParam;
            SPRECORESULTTIMES times = {0};
            wchar_t *text = NULL;
            ISpRecoResult_GetResultTimes(result, &times);
            if (!ended && SUCCEEDED(ISpRecoResult_GetText(result, (ULONG)SP_GETWHOLEPHRASE, (ULONG)SP_GETWHOLEPHRASE, TRUE, &text, NULL)) && text)
                ended = !heard(with, text, times.ullStart + times.ullLength);
            CoTaskMemFree(text);
            ISpRecoResult_Release(result);
        } else if (event.elParamType == SPET_LPARAM_IS_OBJECT && event.lParam) {
            IUnknown_Release((IUnknown *)event.lParam);
        } else if (event.elParamType == SPET_LPARAM_IS_POINTER || event.elParamType == SPET_LPARAM_IS_STRING) {
            CoTaskMemFree((void *)event.lParam);
        }
        count = 0;
    }
    return ended;
}

int32_t ds5_speech_file(const wchar_t *file, uint16_t language, ds5_heard heard, void *with) {
    HRESULT com = CoInitializeEx(NULL, COINIT_MULTITHREADED);
    ISpObjectToken *token = NULL;
    ISpStream *stream = NULL;
    ISpRecognizer *recognizer = NULL;
    ISpRecoContext *context = NULL;
    ISpRecoGrammar *grammar = NULL;
    const ULONGLONG events = SPFEI(SPEI_RECOGNITION) | SPFEI(SPEI_END_SR_STREAM);
    HRESULT result = recognizer_for(language, &token);
    int none = SUCCEEDED(result) && !token;
    if (none) goto done;
    if (SUCCEEDED(result)) result = CoCreateInstance(&CLSID_SpStream, NULL, CLSCTX_ALL, &IID_ISpStream, (void **)&stream);
    if (SUCCEEDED(result)) result = ISpStream_BindToFile(stream, file, SPFM_OPEN_READONLY, NULL, NULL, 0);
    if (SUCCEEDED(result)) result = CoCreateInstance(&CLSID_SpInprocRecognizer, NULL, CLSCTX_ALL, &IID_ISpRecognizer, (void **)&recognizer);
    if (SUCCEEDED(result)) result = ISpRecognizer_SetRecognizer(recognizer, token);
    if (SUCCEEDED(result)) result = ISpRecognizer_SetInput(recognizer, (IUnknown *)stream, TRUE);
    if (SUCCEEDED(result)) result = ISpRecognizer_CreateRecoContext(recognizer, &context);
    if (SUCCEEDED(result)) result = ISpRecoContext_SetNotifyWin32Event(context);
    if (SUCCEEDED(result)) result = ISpRecoContext_SetInterest(context, events, events);
    if (SUCCEEDED(result)) result = ISpRecoContext_CreateGrammar(context, 1, &grammar);
    if (SUCCEEDED(result)) result = ISpRecoGrammar_LoadDictation(grammar, NULL, SPLO_STATIC);
    // The file starts to be read here.
    if (SUCCEEDED(result)) result = ISpRecoGrammar_SetDictationState(grammar, SPRS_ACTIVE);
    // It reads faster than the voice spoke: a minute without a word means it is stuck.
    while (SUCCEEDED(result)) {
        HRESULT waited = ISpRecoContext_WaitForNotifyEvent(context, 60000);
        if (take(context, heard, with)) break;
        if (waited != S_OK) result = FAILED(waited) ? waited : HRESULT_FROM_WIN32(ERROR_TIMEOUT);
    }
done:
    if (grammar) { ISpRecoGrammar_SetDictationState(grammar, SPRS_INACTIVE); ISpRecoGrammar_Release(grammar); }
    if (context) ISpRecoContext_Release(context);
    if (recognizer) { ISpRecognizer_SetRecoState(recognizer, SPRST_INACTIVE); ISpRecognizer_Release(recognizer); }
    if (stream) ISpStream_Release(stream);
    if (token) ISpObjectToken_Release(token);
    if (SUCCEEDED(com)) CoUninitialize();
    return none ? 1 : FAILED(result) ? result : 0;
}

// MARK: text to speech

static ISpVoice *speaker;
static uint16_t speaker_language;

int32_t ds5_voice_speak(const wchar_t *text, uint16_t language, uint16_t volume) {
    HRESULT result = S_OK;
    if (!speaker) {
        CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
        result = CoCreateInstance(&CLSID_SpVoice, NULL, CLSCTX_ALL, &IID_ISpVoice, (void **)&speaker);
        if (FAILED(result)) { speaker = NULL; return result; }
        speaker_language = 0;
    }
    if (language != speaker_language) {
        ISpObjectTokenCategory *category = NULL;
        IEnumSpObjectTokens *found = NULL;
        ISpObjectToken *token = NULL;
        wchar_t wanted[32];
        ULONG count = 0;
        swprintf(wanted, 32, L"Language=%x", language);
        if (SUCCEEDED(CoCreateInstance(&CLSID_SpObjectTokenCategory, NULL, CLSCTX_ALL, &IID_ISpObjectTokenCategory, (void **)&category)) &&
            SUCCEEDED(ISpObjectTokenCategory_SetId(category, SPCAT_VOICES, FALSE)) &&
            SUCCEEDED(ISpObjectTokenCategory_EnumTokens(category, wanted, NULL, &found)) && found &&
            IEnumSpObjectTokens_Next(found, 1, &token, &count) == S_OK) {
            ISpVoice_SetVoice(speaker, token);
        }
        if (token) ISpObjectToken_Release(token);
        if (found) IEnumSpObjectTokens_Release(found);
        if (category) ISpObjectTokenCategory_Release(category);
        speaker_language = language;
    }
    ISpVoice_SetVolume(speaker, volume > 100 ? 100 : volume);
    return ISpVoice_Speak(speaker, text, SPF_ASYNC | SPF_PURGEBEFORESPEAK | SPF_IS_NOT_XML, NULL);
}

void ds5_voice_stop(void) {
    if (speaker) ISpVoice_Speak(speaker, NULL, SPF_ASYNC | SPF_PURGEBEFORESPEAK, NULL);
}

int ds5_voice_speaking(void) {
    SPVOICESTATUS status;
    // Not yet started (0) counts as reading: Speak is asynchronous. Done is SPRS_DONE.
    return speaker && SUCCEEDED(ISpVoice_GetStatus(speaker, &status, NULL)) && status.dwRunningState != SPRS_DONE;
}
