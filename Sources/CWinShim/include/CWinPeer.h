#ifndef CWINPEER_H
#define CWINPEER_H

// The handoff's transport on Windows (PAL's PeerLink, XP-307): TCP with TLS 1.2 and a pre-shared key over Schannel,
// the way prototype H found it works with the Mac, and DNS-SD discovery through the
// system's own responder. Every call blocks; the caller runs them on its own threads.

#include <stdint.h>

typedef struct ds5_peer ds5_peer;
typedef struct ds5_peer_listener ds5_peer_listener;

/// Everything here is IPv4 only: the hop stays on the local network, and proxy tools break IPv6 there.
/// Listens on every address at `port` (`loopback` 1: on 127.0.0.1 only, which never asks the firewall: tests). NULL and a Winsock error (WSAEADDRINUSE: the port is taken).
ds5_peer_listener *ds5_peer_listen(uint16_t port, int32_t loopback, uint32_t *error);
/// One incoming connection; NULL when none came within `timeoutMs` (error WSAETIMEDOUT) or the listener failed.
ds5_peer *ds5_peer_accept(ds5_peer_listener *listener, uint32_t timeoutMs, uint32_t *error);
void ds5_peer_listener_close(ds5_peer_listener *listener);

/// Dials `host` (a name or an IPv4 address, UTF-8) at `port`, trying each of its IPv4 addresses for at most `timeoutMs` in
/// all. `from`: the IPv4 address of this computer to dial from, which keeps it on that address's adapter (NULL: the
/// system chooses). NULL and a Winsock error (WSAECONNREFUSED, WSAETIMEDOUT, WSAHOST_NOT_FOUND, WSAENETUNREACH, ...).
ds5_peer *ds5_peer_connect(const char *host, uint16_t port, const char *from, uint32_t timeoutMs, uint32_t *error);

/// The TLS handshake (`server` 1 on an accepted connection). 0, or the status: an SSPI status, 0xFFFFFFFF when the
/// other end closed the connection (a wrong passphrase looks like this to a client), 0xFFFFFFFE a socket error.
uint32_t ds5_peer_handshake(ds5_peer *peer, int32_t server, const uint8_t *key, uint32_t keyLength,
                            const uint8_t *identity, uint32_t identityLength, uint32_t timeoutMs);
/// Sends all of it; 0, or the status. Safe from one thread while another receives.
uint32_t ds5_peer_send(ds5_peer *peer, const uint8_t *data, uint32_t length);
/// Waits for data: the bytes written to `out`; 0 when the other end said goodbye or closed; -1 an error.
int32_t ds5_peer_receive(ds5_peer *peer, uint8_t *out, uint32_t capacity);
/// The address at the other end into `host`; empty when it is gone.
void ds5_peer_host(ds5_peer *peer, char *host, uint32_t capacity);
/// Ends a waiting `ds5_peer_receive` from another thread (it returns 0); the connection is then of no more use.
void ds5_peer_interrupt(ds5_peer *peer);
/// Says goodbye and frees it. Not while another thread is inside a call on it.
void ds5_peer_close(ds5_peer *peer);

// MARK: discovery

typedef struct ds5_peer_advert ds5_peer_advert;
/// Advertises `instance` (UTF-16, e.g. "<id>._ds-control._tcp.local") at `port` on this computer. NULL when the
/// system has no DNS-SD (Windows before 10 1809) or refused.
ds5_peer_advert *ds5_peer_advertise(const uint16_t *instance, uint16_t port);
void ds5_peer_advert_end(ds5_peer_advert *advert);

/// Each instance found for `service` (UTF-16, e.g. "_ds-control._tcp.local"): its full name, `ttl` 0 when it left.
/// On a system thread.
typedef void (*ds5_peer_seen)(void *context, const uint16_t *instance, uint32_t ttl);
typedef struct ds5_peer_browser ds5_peer_browser;
ds5_peer_browser *ds5_peer_browse(const uint16_t *service, ds5_peer_seen seen, void *context);
/// After this returns no more calls of `seen` come.
void ds5_peer_browse_end(ds5_peer_browser *browser);
/// Where `instance` is: its IPv4 address, else its name (UTF-8), into `host` and its port. 0, or an error.
uint32_t ds5_peer_resolve(const uint16_t *instance, uint32_t timeoutMs, char *host, uint32_t capacity, uint16_t *port);

/// This computer's IPv4 addresses on network adapters that are up (Ethernet and Wi-Fi only: no loopback, tunnels or
/// virtual adapters), for the person to type into the other computer; each into `each`.
typedef void (*ds5_peer_address)(void *context, const char *address);
void ds5_peer_addresses(ds5_peer_address each, void *context);

#endif
