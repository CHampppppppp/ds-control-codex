// See include/CWinPeer.h. The TLS part is prototype H's (branch xplat/spike-h-relay)
// with the choices it settled on: the old SCHANNEL_CRED pinned to 128-bit ciphers (so two Windows agree on the Mac's
// suite 0x00A8 too), the key and identity handed over on every call, TLS 1.2 only.
#define SECURITY_WIN32
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <mstcpip.h>
#include <windows.h>
#include <windns.h>
#include <iphlpapi.h>
#include <sspi.h>
#include <schannel.h>
#include <stdlib.h>
#include <string.h>
#include "CWinPeer.h"

#define INCOMING 65536

struct ds5_peer {
    SOCKET socket;
    int server, haveCredentials;
    CredHandle credentials;
    CtxtHandle context;
    SecPkgContext_StreamSizes sizes;
    uint8_t *incoming, *plain, *outgoing;   // ciphertext not used yet; plaintext not handed out yet; one record
    uint32_t incomingCount, plainOffset, plainCount;
    int ended, needMore;
    CRITICAL_SECTION sending;
};
struct ds5_peer_listener { SOCKET socket; };

static void start_sockets(void) {
    static LONG started = 0;
    if (InterlockedCompareExchange(&started, 1, 0) == 0) { WSADATA data; WSAStartup(MAKEWORD(2, 2), &data); }
}

static ds5_peer *wrap(SOCKET s) {
    ds5_peer *peer = calloc(1, sizeof *peer);
    BOOL yes = TRUE;
    setsockopt(s, IPPROTO_TCP, TCP_NODELAY, (const char *)&yes, sizeof yes);
    // As the Mac: probe after 2 s of quiet, every second, give up after 3 (a peer that vanished is noticed in 5 s).
    setsockopt(s, SOL_SOCKET, SO_KEEPALIVE, (const char *)&yes, sizeof yes);
    DWORD idle = 2, interval = 1, count = 3;
    setsockopt(s, IPPROTO_TCP, TCP_KEEPIDLE, (const char *)&idle, sizeof idle);
    setsockopt(s, IPPROTO_TCP, TCP_KEEPINTVL, (const char *)&interval, sizeof interval);
    setsockopt(s, IPPROTO_TCP, TCP_KEEPCNT, (const char *)&count, sizeof count);
    // Keep-alive asks only while nothing is on its way; data that is not answered is given up after 5 s (PAL's PeerPath).
    DWORD giveUp = 5;
    setsockopt(s, IPPROTO_TCP, TCP_MAXRT, (const char *)&giveUp, sizeof giveUp);
    peer->socket = s;
    peer->incoming = malloc(INCOMING);
    peer->plain = malloc(INCOMING);
    SecInvalidateHandle(&peer->context);
    SecInvalidateHandle(&peer->credentials);
    InitializeCriticalSection(&peer->sending);
    return peer;
}

// MARK: sockets

ds5_peer_listener *ds5_peer_listen(uint16_t port, int32_t loopback, uint32_t *error) {
    start_sockets();
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) { *error = (uint32_t)WSAGetLastError(); return NULL; }
    BOOL yes = TRUE;
    setsockopt(s, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (const char *)&yes, sizeof yes);
    struct sockaddr_in address;
    memset(&address, 0, sizeof address);
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(loopback ? INADDR_LOOPBACK : INADDR_ANY);
    address.sin_port = htons(port);
    if (bind(s, (struct sockaddr *)&address, sizeof address) != 0 || listen(s, 8) != 0) {
        *error = (uint32_t)WSAGetLastError();
        closesocket(s);
        return NULL;
    }
    ds5_peer_listener *listener = calloc(1, sizeof *listener);
    listener->socket = s;
    return listener;
}

ds5_peer *ds5_peer_accept(ds5_peer_listener *listener, uint32_t timeoutMs, uint32_t *error) {
    fd_set readable;
    FD_ZERO(&readable);
    FD_SET(listener->socket, &readable);
    struct timeval wait = { (long)(timeoutMs / 1000), (long)(timeoutMs % 1000) * 1000 };
    int ready = select(0, &readable, NULL, NULL, &wait);
    if (ready <= 0) { *error = ready == 0 ? WSAETIMEDOUT : (uint32_t)WSAGetLastError(); return NULL; }
    SOCKET s = accept(listener->socket, NULL, NULL);
    if (s == INVALID_SOCKET) { *error = (uint32_t)WSAGetLastError(); return NULL; }
    return wrap(s);
}

void ds5_peer_listener_close(ds5_peer_listener *listener) {
    if (!listener) return;
    closesocket(listener->socket);
    free(listener);
}

/// One address, without blocking longer than `timeoutMs`.
static SOCKET dial(const struct addrinfo *at, const char *from, uint32_t timeoutMs, uint32_t *error) {
    SOCKET s = socket(at->ai_family, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) { *error = (uint32_t)WSAGetLastError(); return s; }
    if (from) {
        struct sockaddr_in own;
        memset(&own, 0, sizeof own);
        own.sin_family = AF_INET;
        if (inet_pton(AF_INET, from, &own.sin_addr) != 1 || bind(s, (struct sockaddr *)&own, sizeof own) != 0) {
            *error = (uint32_t)WSAGetLastError(); closesocket(s); return INVALID_SOCKET;
        }
    }
    u_long nonBlocking = 1;
    ioctlsocket(s, FIONBIO, &nonBlocking);
    if (connect(s, at->ai_addr, (int)at->ai_addrlen) != 0 && WSAGetLastError() != WSAEWOULDBLOCK) {
        *error = (uint32_t)WSAGetLastError(); closesocket(s); return INVALID_SOCKET;
    }
    fd_set writable, failed;
    FD_ZERO(&writable); FD_SET(s, &writable);
    FD_ZERO(&failed); FD_SET(s, &failed);
    struct timeval wait = { (long)(timeoutMs / 1000), (long)(timeoutMs % 1000) * 1000 };
    int ready = select(0, NULL, &writable, &failed, &wait);
    if (ready <= 0 || FD_ISSET(s, &failed)) {
        int code = WSAETIMEDOUT, size = sizeof code;
        if (ready > 0) getsockopt(s, SOL_SOCKET, SO_ERROR, (char *)&code, &size);
        *error = (uint32_t)code; closesocket(s); return INVALID_SOCKET;
    }
    nonBlocking = 0;
    ioctlsocket(s, FIONBIO, &nonBlocking);
    return s;
}

ds5_peer *ds5_peer_connect(const char *host, uint16_t port, const char *from, uint32_t timeoutMs, uint32_t *error) {
    start_sockets();
    char service[8];
    wsprintfA(service, "%u", (unsigned)port);
    struct addrinfo hints, *found = NULL;
    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_protocol = IPPROTO_TCP;
    int result = getaddrinfo(host, service, &hints, &found);
    if (result != 0) { *error = (uint32_t)result; return NULL; }
    int count = 0;
    for (struct addrinfo *at = found; at; at = at->ai_next) count++;
    SOCKET s = INVALID_SOCKET;
    for (struct addrinfo *at = found; at && s == INVALID_SOCKET; at = at->ai_next, count--)
        s = dial(at, from, timeoutMs / (uint32_t)(count > 0 ? count : 1), error);
    freeaddrinfo(found);
    return s == INVALID_SOCKET ? NULL : wrap(s);
}

static int send_all(ds5_peer *peer, const uint8_t *bytes, uint32_t length) {
    uint32_t sent = 0;
    while (sent < length) {
        int count = send(peer->socket, (const char *)bytes + sent, (int)(length - sent), 0);
        if (count <= 0) return 0;
        sent += (uint32_t)count;
    }
    return 1;
}

/// More ciphertext: the bytes read, 0 when the other end closed, -1 an error.
static int read_more(ds5_peer *peer) {
    if (peer->incomingCount >= INCOMING) { WSASetLastError(WSAENOBUFS); return -1; }
    int count = recv(peer->socket, (char *)peer->incoming + peer->incomingCount, (int)(INCOMING - peer->incomingCount), 0);
    if (count > 0) peer->incomingCount += (uint32_t)count;
    return count;
}

static void keep_left_over(ds5_peer *peer, uint32_t leftOver) {
    if (leftOver > peer->incomingCount) leftOver = peer->incomingCount;
    memmove(peer->incoming, peer->incoming + peer->incomingCount - leftOver, leftOver);
    peer->incomingCount = leftOver;
}

// MARK: the handshake

#define CLIENT_FLAGS (ISC_REQ_ALLOCATE_MEMORY | ISC_REQ_CONFIDENTIALITY | ISC_REQ_SEQUENCE_DETECT | ISC_REQ_REPLAY_DETECT | \
                      ISC_REQ_STREAM | ISC_REQ_USE_SUPPLIED_CREDS | ISC_REQ_EXTENDED_ERROR)
#define SERVER_FLAGS (ASC_REQ_ALLOCATE_MEMORY | ASC_REQ_CONFIDENTIALITY | ASC_REQ_SEQUENCE_DETECT | ASC_REQ_REPLAY_DETECT | \
                      ASC_REQ_STREAM | ASC_REQ_EXTENDED_ERROR)

static uint32_t sized(uint8_t *out, const uint8_t *bytes, uint32_t length) {
    if (length > 256) length = 256;
    out[0] = (uint8_t)(length & 0xFF);
    out[1] = (uint8_t)(length >> 8);
    memcpy(out + 2, bytes, length);
    return length + 2;
}

uint32_t ds5_peer_handshake(ds5_peer *peer, int32_t server, const uint8_t *key, uint32_t keyLength,
                            const uint8_t *identity, uint32_t identityLength, uint32_t timeoutMs) {
    uint8_t keyBuffer[2 + 256], identityBuffer[2 + 256];
    uint32_t keySize = sized(keyBuffer, key, keyLength), identitySize = sized(identityBuffer, identity, identityLength);
    WCHAR target[] = L"ds-control";
    DWORD wait = timeoutMs;
    setsockopt(peer->socket, SOL_SOCKET, SO_RCVTIMEO, (const char *)&wait, sizeof wait);
    setsockopt(peer->socket, SOL_SOCKET, SO_SNDTIMEO, (const char *)&wait, sizeof wait);
    peer->server = server;

    SCHANNEL_CRED credentials;
    TimeStamp expiry;
    memset(&credentials, 0, sizeof credentials);
    credentials.dwVersion = SCHANNEL_CRED_VERSION;
    credentials.grbitEnabledProtocols = server ? SP_PROT_TLS1_2_SERVER : SP_PROT_TLS1_2_CLIENT;
    credentials.dwMinimumCipherStrength = 128;
    credentials.dwMaximumCipherStrength = 128;
    credentials.dwFlags = SCH_USE_PRESHAREDKEY_ONLY | SCH_USE_STRONG_CRYPTO | SCH_CRED_DISABLE_RECONNECTS | (server ? 0 : SCH_CRED_NO_DEFAULT_CREDS);
    SECURITY_STATUS status = AcquireCredentialsHandleW(NULL, UNISP_NAME_W, server ? SECPKG_CRED_INBOUND : SECPKG_CRED_OUTBOUND,
                                                       NULL, &credentials, NULL, NULL, &peer->credentials, &expiry);
    if (status != SEC_E_OK) return (uint32_t)status;
    peer->haveCredentials = 1;

    uint32_t result = 0;
    int needRead = server;
    for (;;) {
        if (needRead) {
            int count = read_more(peer);
            if (count <= 0) { result = count == 0 ? 0xFFFFFFFF : 0xFFFFFFFE; break; }
        }
        SecBuffer in[4] = {
            { peer->incomingCount, SECBUFFER_TOKEN, peer->incoming },
            { 0, SECBUFFER_EMPTY, NULL },
            { keySize, SECBUFFER_PRESHARED_KEY, keyBuffer },
            { identitySize, SECBUFFER_PRESHARED_KEY_IDENTITY, identityBuffer },
        };
        SecBufferDesc inDescription = { SECBUFFER_VERSION, 4, in };
        SecBuffer out[2] = { { 0, SECBUFFER_TOKEN, NULL }, { 0, SECBUFFER_EMPTY, NULL } };
        SecBufferDesc outDescription = { SECBUFFER_VERSION, 2, out };
        int have = SecIsValidHandle(&peer->context);
        ULONG attributes = 0;
        status = server
            ? AcceptSecurityContext(&peer->credentials, have ? &peer->context : NULL, &inDescription, SERVER_FLAGS, 0,
                                    &peer->context, &outDescription, &attributes, &expiry)
            : InitializeSecurityContextW(&peer->credentials, have ? &peer->context : NULL, target, CLIENT_FLAGS, 0, 0,
                                         &inDescription, 0, &peer->context, &outDescription, &attributes, &expiry);
        uint32_t leftOver = 0;
        for (int i = 0; i < 4; i++) if (in[i].BufferType == SECBUFFER_EXTRA) leftOver = in[i].cbBuffer;
        int wrote = 1;
        if (out[0].pvBuffer && out[0].cbBuffer > 0) wrote = send_all(peer, out[0].pvBuffer, out[0].cbBuffer);
        for (int i = 0; i < 2; i++) if (out[i].pvBuffer) FreeContextBuffer(out[i].pvBuffer);
        if (!wrote) { result = 0xFFFFFFFE; break; }
        if (status == SEC_E_INCOMPLETE_MESSAGE) { needRead = 1; continue; }
        if (status == SEC_I_INCOMPLETE_CREDENTIALS) { keep_left_over(peer, leftOver); needRead = 0; continue; }
        if (status == SEC_I_CONTINUE_NEEDED) { keep_left_over(peer, leftOver); needRead = peer->incomingCount == 0; continue; }
        if (status != SEC_E_OK) { result = (uint32_t)status; break; }
        keep_left_over(peer, leftOver);
        status = QueryContextAttributesW(&peer->context, SECPKG_ATTR_STREAM_SIZES, &peer->sizes);
        if (status != SEC_E_OK) { result = (uint32_t)status; break; }
        peer->outgoing = malloc(peer->sizes.cbHeader + peer->sizes.cbMaximumMessage + peer->sizes.cbTrailer);
        // From here on a read waits as long as it takes (keepalive notices a peer that vanished).
        wait = 0;
        setsockopt(peer->socket, SOL_SOCKET, SO_RCVTIMEO, (const char *)&wait, sizeof wait);
        break;
    }
    SecureZeroMemory(keyBuffer, sizeof keyBuffer);
    return result;
}

// MARK: data

uint32_t ds5_peer_send(ds5_peer *peer, const uint8_t *data, uint32_t length) {
    if (!peer->outgoing) return (uint32_t)SEC_E_INVALID_HANDLE;
    uint32_t result = 0, sent = 0;
    EnterCriticalSection(&peer->sending);
    while (sent < length && result == 0) {
        uint32_t part = length - sent;
        if (part > peer->sizes.cbMaximumMessage) part = peer->sizes.cbMaximumMessage;
        uint8_t *record = peer->outgoing;
        memcpy(record + peer->sizes.cbHeader, data + sent, part);
        SecBuffer buffers[4] = {
            { peer->sizes.cbHeader, SECBUFFER_STREAM_HEADER, record },
            { part, SECBUFFER_DATA, record + peer->sizes.cbHeader },
            { peer->sizes.cbTrailer, SECBUFFER_STREAM_TRAILER, record + peer->sizes.cbHeader + part },
            { 0, SECBUFFER_EMPTY, NULL },
        };
        SecBufferDesc description = { SECBUFFER_VERSION, 4, buffers };
        SECURITY_STATUS status = EncryptMessage(&peer->context, 0, &description, 0);
        if (status != SEC_E_OK) result = (uint32_t)status;
        else if (!send_all(peer, record, buffers[0].cbBuffer + buffers[1].cbBuffer + buffers[2].cbBuffer)) result = 0xFFFFFFFE;
        sent += part;
    }
    LeaveCriticalSection(&peer->sending);
    return result;
}

int32_t ds5_peer_receive(ds5_peer *peer, uint8_t *out, uint32_t capacity) {
    for (;;) {
        if (peer->plainCount > 0) {
            uint32_t count = peer->plainCount < capacity ? peer->plainCount : capacity;
            memcpy(out, peer->plain + peer->plainOffset, count);
            peer->plainOffset += count;
            peer->plainCount -= count;
            return (int32_t)count;
        }
        if (peer->ended) return 0;
        if (peer->incomingCount == 0 || peer->needMore) {
            int count = read_more(peer);
            if (count == 0) { peer->ended = 1; return 0; }
            if (count < 0) return -1;
        }
        SecBuffer buffers[4] = {
            { peer->incomingCount, SECBUFFER_DATA, peer->incoming },
            { 0, SECBUFFER_EMPTY, NULL }, { 0, SECBUFFER_EMPTY, NULL }, { 0, SECBUFFER_EMPTY, NULL },
        };
        SecBufferDesc description = { SECBUFFER_VERSION, 4, buffers };
        SECURITY_STATUS status = DecryptMessage(&peer->context, &description, 0, NULL);
        if (status == SEC_E_INCOMPLETE_MESSAGE) { peer->needMore = 1; continue; }
        peer->needMore = 0;
        if (status == SEC_I_CONTEXT_EXPIRED) { peer->ended = 1; peer->incomingCount = 0; return 0; }
        if (status != SEC_E_OK) return -1;
        uint32_t leftOver = 0;
        for (int i = 0; i < 4; i++) {
            if (buffers[i].BufferType == SECBUFFER_DATA && buffers[i].cbBuffer > 0) {
                memcpy(peer->plain, buffers[i].pvBuffer, buffers[i].cbBuffer);
                peer->plainOffset = 0;
                peer->plainCount = buffers[i].cbBuffer;
            }
            if (buffers[i].BufferType == SECBUFFER_EXTRA) leftOver = buffers[i].cbBuffer;
        }
        keep_left_over(peer, leftOver);
    }
}

void ds5_peer_host(ds5_peer *peer, char *host, uint32_t capacity) {
    struct sockaddr_in at;
    int size = sizeof at;
    if (capacity == 0) return;
    host[0] = 0;
    if (getpeername(peer->socket, (struct sockaddr *)&at, &size) != 0) return;
    inet_ntop(AF_INET, &at.sin_addr, host, capacity);
}

void ds5_peer_interrupt(ds5_peer *peer) { shutdown(peer->socket, SD_BOTH); }

void ds5_peer_close(ds5_peer *peer) {
    if (!peer) return;
    if (peer->outgoing && !peer->ended) {
        DWORD kind = SCHANNEL_SHUTDOWN;
        SecBuffer control = { sizeof kind, SECBUFFER_TOKEN, &kind };
        SecBufferDesc controlDescription = { SECBUFFER_VERSION, 1, &control };
        if (ApplyControlToken(&peer->context, &controlDescription) == SEC_E_OK) {
            SecBuffer out = { 0, SECBUFFER_TOKEN, NULL };
            SecBufferDesc outDescription = { SECBUFFER_VERSION, 1, &out };
            ULONG attributes = 0;
            TimeStamp expiry;
            WCHAR target[] = L"ds-control";
            if (peer->server) AcceptSecurityContext(&peer->credentials, &peer->context, NULL, SERVER_FLAGS, 0, NULL, &outDescription, &attributes, &expiry);
            else InitializeSecurityContextW(&peer->credentials, &peer->context, target, CLIENT_FLAGS, 0, 0, NULL, 0, &peer->context, &outDescription, &attributes, &expiry);
            if (out.pvBuffer) {
                if (out.cbBuffer > 0) send_all(peer, out.pvBuffer, out.cbBuffer);
                FreeContextBuffer(out.pvBuffer);
            }
        }
    }
    shutdown(peer->socket, SD_SEND);
    closesocket(peer->socket);
    if (SecIsValidHandle(&peer->context)) DeleteSecurityContext(&peer->context);
    if (peer->haveCredentials) FreeCredentialsHandle(&peer->credentials);
    DeleteCriticalSection(&peer->sending);
    free(peer->incoming); free(peer->plain); free(peer->outgoing);
    free(peer);
}

// MARK: discovery

struct ds5_peer_advert { PDNS_SERVICE_INSTANCE instance; DNS_SERVICE_CANCEL cancel; HANDLE done; DWORD status; };

static VOID WINAPI registered(DWORD status, PVOID context, PDNS_SERVICE_INSTANCE instance) {
    ds5_peer_advert *advert = context;
    advert->status = status;
    if (instance) DnsServiceFreeInstance(instance);
    SetEvent(advert->done);
}

ds5_peer_advert *ds5_peer_advertise(const uint16_t *instance, uint16_t port) {
    WCHAR computer[MAX_COMPUTERNAME_LENGTH + 1], host[MAX_COMPUTERNAME_LENGTH + 8];
    DWORD size = MAX_COMPUTERNAME_LENGTH + 1;
    if (!GetComputerNameW(computer, &size)) return NULL;
    wsprintfW(host, L"%s.local", computer);
    ds5_peer_advert *advert = calloc(1, sizeof *advert);
    advert->instance = DnsServiceConstructInstance((PCWSTR)instance, host, NULL, NULL, port, 0, 0, 0, NULL, NULL);
    advert->done = CreateEventW(NULL, TRUE, FALSE, NULL);
    DNS_SERVICE_REGISTER_REQUEST request;
    memset(&request, 0, sizeof request);
    request.Version = DNS_QUERY_REQUEST_VERSION1;
    request.pServiceInstance = advert->instance;
    request.pRegisterCompletionCallback = registered;
    request.pQueryContext = advert;
    if (!advert->instance || DnsServiceRegister(&request, &advert->cancel) != DNS_REQUEST_PENDING) {
        if (advert->instance) DnsServiceFreeInstance(advert->instance);
        CloseHandle(advert->done); free(advert);
        return NULL;
    }
    return advert;
}

void ds5_peer_advert_end(ds5_peer_advert *advert) {
    if (!advert) return;
    // Waits for the registration's answer first: deregistering one still pending is not allowed.
    if (WaitForSingleObject(advert->done, 3000) == WAIT_OBJECT_0 && advert->status == ERROR_SUCCESS) {
        DNS_SERVICE_REGISTER_REQUEST request;
        memset(&request, 0, sizeof request);
        request.Version = DNS_QUERY_REQUEST_VERSION1;
        request.pServiceInstance = advert->instance;
        request.pRegisterCompletionCallback = registered;
        request.pQueryContext = advert;
        ResetEvent(advert->done);
        if (DnsServiceDeRegister(&request, NULL) == DNS_REQUEST_PENDING) WaitForSingleObject(advert->done, 3000);
    } else {
        DnsServiceRegisterCancel(&advert->cancel);
    }
    DnsServiceFreeInstance(advert->instance);
    CloseHandle(advert->done);
    free(advert);
}

struct ds5_peer_browser { DNS_SERVICE_CANCEL cancel; ds5_peer_seen seen; void *context; SRWLOCK lock; int ended; };

static VOID WINAPI browsed(DWORD status, PVOID context, PDNS_RECORD records) {
    ds5_peer_browser *browser = context;
    AcquireSRWLockShared(&browser->lock);
    if (status == ERROR_SUCCESS && !browser->ended)
        for (PDNS_RECORD r = records; r; r = r->pNext)
            if (r->wType == DNS_TYPE_PTR && r->Data.PTR.pNameHost) browser->seen(browser->context, (const uint16_t *)r->Data.PTR.pNameHost, r->dwTtl);
    ReleaseSRWLockShared(&browser->lock);
    if (records) DnsRecordListFree(records, DnsFreeRecordList);
}

ds5_peer_browser *ds5_peer_browse(const uint16_t *service, ds5_peer_seen seen, void *context) {
    ds5_peer_browser *browser = calloc(1, sizeof *browser);
    browser->seen = seen; browser->context = context;
    InitializeSRWLock(&browser->lock);
    DNS_SERVICE_BROWSE_REQUEST request;
    memset(&request, 0, sizeof request);
    request.Version = DNS_QUERY_REQUEST_VERSION1;
    request.QueryName = (PCWSTR)service;
    request.pBrowseCallback = browsed;
    request.pQueryContext = browser;
    if (DnsServiceBrowse(&request, &browser->cancel) != DNS_REQUEST_PENDING) { free(browser); return NULL; }
    return browser;
}

void ds5_peer_browse_end(ds5_peer_browser *browser) {
    if (!browser) return;
    DnsServiceBrowseCancel(&browser->cancel);
    AcquireSRWLockExclusive(&browser->lock);
    browser->ended = 1;
    ReleaseSRWLockExclusive(&browser->lock);
    // A callback already past the check may still be running on the system's thread: the struct stays (a few bytes,
    // once per link) instead of being freed under it.
}

typedef struct { HANDLE done; DWORD status; char *host; uint32_t capacity; uint16_t port; } resolving;

static VOID WINAPI resolved(DWORD status, PVOID context, PDNS_SERVICE_INSTANCE instance) {
    resolving *r = context;
    r->status = status;
    if (status == ERROR_SUCCESS && instance) {
        r->port = instance->wPort;
        if (instance->ip4Address) {
            IN_ADDR address; address.S_un.S_addr = *instance->ip4Address;
            inet_ntop(AF_INET, &address, r->host, r->capacity);
        } else if (instance->pszHostName) {   // only an IPv6 address was told: the dial asks for the name's IPv4 one
            WideCharToMultiByte(CP_UTF8, 0, instance->pszHostName, -1, r->host, (int)r->capacity, NULL, NULL);
        } else {
            r->status = ERROR_NOT_FOUND;
        }
    }
    if (instance) DnsServiceFreeInstance(instance);
    SetEvent(r->done);
}

uint32_t ds5_peer_resolve(const uint16_t *instance, uint32_t timeoutMs, char *host, uint32_t capacity, uint16_t *port) {
    resolving *r = calloc(1, sizeof *r);
    r->done = CreateEventW(NULL, TRUE, FALSE, NULL);
    r->host = malloc(capacity); r->host[0] = 0; r->capacity = capacity;
    DNS_SERVICE_RESOLVE_REQUEST request;
    DNS_SERVICE_CANCEL cancel;
    memset(&request, 0, sizeof request);
    request.Version = DNS_QUERY_REQUEST_VERSION1;
    request.QueryName = (PWSTR)instance;
    request.pResolveCompletionCallback = resolved;
    request.pQueryContext = r;
    DWORD status = DnsServiceResolve(&request, &cancel);
    if (status != DNS_REQUEST_PENDING) { CloseHandle(r->done); free(r->host); free(r); return status; }
    if (WaitForSingleObject(r->done, timeoutMs) != WAIT_OBJECT_0) {
        DnsServiceResolveCancel(&cancel);
        // The answer may still come: `r` is left to it.
        return ERROR_TIMEOUT;
    }
    status = r->status;
    if (status == ERROR_SUCCESS) { memcpy(host, r->host, capacity); *port = r->port; }
    CloseHandle(r->done); free(r->host); free(r);
    return status;
}

// MARK: this computer's addresses

void ds5_peer_addresses(ds5_peer_address each, void *context) {
    ULONG size = 16384;
    IP_ADAPTER_ADDRESSES *list = NULL;
    ULONG flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER | GAA_FLAG_INCLUDE_GATEWAYS;
    for (int tries = 0; tries < 3; tries++) {
        list = malloc(size);
        ULONG result = GetAdaptersAddresses(AF_INET, flags, NULL, list, &size);
        if (result == ERROR_SUCCESS) break;
        free(list); list = NULL;
        if (result != ERROR_BUFFER_OVERFLOW) return;
    }
    if (!list) return;
    for (IP_ADAPTER_ADDRESSES *a = list; a; a = a->Next) {
        if (a->OperStatus != IfOperStatusUp || (a->IfType != IF_TYPE_ETHERNET_CSMACD && a->IfType != IF_TYPE_IEEE80211)) continue;
        // No gateway: a host-only network (Hyper-V and WSL's vEthernet), which the other computer cannot reach.
        if (!a->FirstGatewayAddress) continue;
        for (IP_ADAPTER_UNICAST_ADDRESS *u = a->FirstUnicastAddress; u; u = u->Next) {
            char text[64];
            struct sockaddr_in *in = (struct sockaddr_in *)u->Address.lpSockaddr;
            if (!inet_ntop(AF_INET, &in->sin_addr, text, sizeof text)) continue;
            uint32_t host = ntohl(in->sin_addr.s_addr);
            // Self-assigned (169.254/16), and 198.18/15, which VPN and proxy tools take for their virtual adapters.
            if ((host >> 16) == 0xA9FE || (host >> 17) == (0xC612 >> 1)) continue;
            each(context, text);
        }
    }
    free(list);
}
