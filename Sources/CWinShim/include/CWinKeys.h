// The keys and buttons this program holds down, in memory shared with its watchdog (XP-205; first measured in prototype
// E). In C because it also runs inside a crash, where nothing may be allocated or locked.
#ifndef CWINKEYS_H
#define CWINKEYS_H

#include <stdint.h>

/// One thing that is down: 0x10000 | scan code (0xE0xx for an extended key), or 0x20000 | 0 left, 1 right, 2 middle as
/// the system counts them (a swapped mouse is already swapped).
typedef uint32_t ds5_held;

/// Opens or makes the memory of that name, for this session only. NULL when the system gave none.
void *ds5_keys_open(const uint16_t *name);
/// One writer: the engine. Called before the press and after the release. 0 when there is no room.
int ds5_keys_hold(void *keys, ds5_held held);
void ds5_keys_settle(void *keys, ds5_held held);
int ds5_keys_count(const void *keys);
/// The engine is alive. Only needed while something is held.
void ds5_keys_beat(void *keys);
/// Sends the release of everything held, marked with `mark`. With `forget` nothing is held any more afterwards.
/// How many the system took.
int ds5_keys_release(void *keys, uint64_t mark, int forget);

/// In this process: when it crashes, its keys are let go first, before anything else is done about the crash. Once.
void ds5_keys_release_on_crash(void *keys, uint64_t mark);
/// The watchdog's whole work: returns after the process ended (0) or when it could not be watched (1), its keys let go.
/// Also lets go when the engine has not beaten for `stale_ms` while something is held.
int ds5_keys_watch(void *keys, uint32_t process, uint32_t stale_ms, uint64_t mark);

#endif
