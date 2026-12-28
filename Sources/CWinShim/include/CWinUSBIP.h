#ifndef CWINUSBIP_H
#define CWINUSBIP_H

#include <stdint.h>

// XP-302, D4: the plain TCP of the controller microphone's USB/IP server (DSAudio's USBIPMicrophone), on 127.0.0.1
// only, so the firewall is never asked. Every call blocks; the caller runs them on its own threads.

/// Listens on 127.0.0.1 at `port`. NULL and a Winsock error (WSAEADDRINUSE: the port is taken).
void *ds5_usbip_listen(uint16_t port, uint32_t *error);
/// One incoming connection, and the process that made it (4: the system, as a driver's connection is); NULL when none
/// came within `timeoutMs` or the listener failed.
void *ds5_usbip_accept(void *listener, uint32_t timeoutMs, uint32_t *owner);
void ds5_usbip_listener_close(void *listener);
/// Exactly `count` bytes: 1, or 0 when the connection ended.
int32_t ds5_usbip_read(void *connection, uint8_t *out, uint32_t count);
/// All of it: 1, or 0 when the connection ended. Safe from one thread while another reads.
int32_t ds5_usbip_write(void *connection, const uint8_t *bytes, uint32_t count);
/// Ends a waiting read from another thread; the connection is then of no more use.
void ds5_usbip_interrupt(void *connection);
void ds5_usbip_close(void *connection);

#endif
