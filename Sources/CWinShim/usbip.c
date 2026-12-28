// XP-302, D4: plain TCP on 127.0.0.1 for the controller microphone's USB/IP server (CWinUSBIP.h).
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <stdlib.h>
#include "CWinUSBIP.h"

static void start(void) {
    static LONG started = 0;
    if (InterlockedCompareExchange(&started, 1, 0) == 0) { WSADATA data; WSAStartup(MAKEWORD(2, 2), &data); }
}

void *ds5_usbip_listen(uint16_t port, uint32_t *error) {
    start();
    SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (s == INVALID_SOCKET) { *error = (uint32_t)WSAGetLastError(); return NULL; }
    BOOL yes = TRUE;
    setsockopt(s, SOL_SOCKET, SO_EXCLUSIVEADDRUSE, (const char *)&yes, sizeof yes);
    struct sockaddr_in address = {0};
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(s, (struct sockaddr *)&address, sizeof address) != 0 || listen(s, 4) != 0) {
        *error = (uint32_t)WSAGetLastError(); closesocket(s); return NULL;
    }
    SOCKET *listener = malloc(sizeof(SOCKET));
    *listener = s;
    return listener;
}

/// Who made the connection whose far end is `remote` (port, network order): from the system's table of connections.
static uint32_t owner_of(USHORT localPort, USHORT remotePort) {
    DWORD size = 0;
    GetExtendedTcpTable(NULL, &size, FALSE, AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS, 0);
    MIB_TCPTABLE_OWNER_PID *table = malloc(size);
    uint32_t owner = 0;
    if (table && GetExtendedTcpTable(table, &size, FALSE, AF_INET, TCP_TABLE_OWNER_PID_CONNECTIONS, 0) == NO_ERROR) {
        for (DWORD i = 0; i < table->dwNumEntries; i++) {
            MIB_TCPROW_OWNER_PID *row = &table->table[i];
            // The other end's own row: its local port is our remote one, its remote port is ours.
            if ((USHORT)row->dwLocalPort == remotePort && (USHORT)row->dwRemotePort == localPort
                && row->dwLocalAddr == htonl(INADDR_LOOPBACK)) { owner = row->dwOwningPid; break; }
        }
    }
    free(table);
    return owner;
}

void *ds5_usbip_accept(void *listener, uint32_t timeoutMs, uint32_t *owner) {
    SOCKET s = *(SOCKET *)listener;
    fd_set ready; FD_ZERO(&ready); FD_SET(s, &ready);
    struct timeval wait = { (long)(timeoutMs / 1000), (long)(timeoutMs % 1000) * 1000 };
    if (select(0, &ready, NULL, NULL, &wait) <= 0) return NULL;
    struct sockaddr_in remote = {0}, local = {0};
    int size = sizeof remote, localSize = sizeof local;
    SOCKET c = accept(s, (struct sockaddr *)&remote, &size);
    if (c == INVALID_SOCKET) return NULL;
    getsockname(c, (struct sockaddr *)&local, &localSize);
    *owner = owner_of(local.sin_port, remote.sin_port);
    BOOL yes = TRUE;
    setsockopt(c, IPPROTO_TCP, TCP_NODELAY, (const char *)&yes, sizeof yes);
    SOCKET *connection = malloc(sizeof(SOCKET));
    *connection = c;
    return connection;
}

void ds5_usbip_listener_close(void *listener) {
    if (!listener) return;
    closesocket(*(SOCKET *)listener);
    free(listener);
}

int32_t ds5_usbip_read(void *connection, uint8_t *out, uint32_t count) {
    SOCKET c = *(SOCKET *)connection;
    uint32_t got = 0;
    while (got < count) {
        int n = recv(c, (char *)out + got, (int)(count - got), 0);
        if (n <= 0) return 0;
        got += (uint32_t)n;
    }
    return 1;
}

int32_t ds5_usbip_write(void *connection, const uint8_t *bytes, uint32_t count) {
    SOCKET c = *(SOCKET *)connection;
    uint32_t sent = 0;
    while (sent < count) {
        int n = send(c, (const char *)bytes + sent, (int)(count - sent), 0);
        if (n <= 0) return 0;
        sent += (uint32_t)n;
    }
    return 1;
}

void ds5_usbip_interrupt(void *connection) { if (connection) shutdown(*(SOCKET *)connection, SD_BOTH); }

void ds5_usbip_close(void *connection) {
    if (!connection) return;
    closesocket(*(SOCKET *)connection);
    free(connection);
}
