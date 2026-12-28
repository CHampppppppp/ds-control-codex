#ifndef CWIN_DOUBAO_H
#define CWIN_DOUBAO_H
#include <stdint.h>

/// XP-310: the Doubao input method's own interface for dictation (it ignores injected held keys). Its installed
/// `rpc.dll` sends numbered messages on its pipe. Loaded from its own folder; never unloaded (the library keeps
/// per-thread clients). 1 on success, 0 with `*error` (Win32) otherwise.
int32_t ds5_doubao_open(const unsigned short *library, uint32_t *error);
/// One message (state 0x3EE, start 0x3EF, stop 0x3F0, show wave 0x3F4); its answer, -1 when not open.
int32_t ds5_doubao_send(int32_t message, int32_t wp, int32_t lp);

#endif
