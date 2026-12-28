// The system's file panels (XP-207): COM. On a thread with a message loop, in a single-threaded apartment.
#ifndef CWINPANELS_H
#define CWINPANELS_H

#include <stdint.h>

enum { DS5_PANEL_OPEN, DS5_PANEL_OPEN_MANY, DS5_PANEL_FOLDER, DS5_PANEL_SAVE };

/// Shows the panel and waits. `name`: the file name to start with, or NULL. `types`: patterns such as "*.wav;*.mp3", or
/// NULL for every file. `button`: what the button says, or NULL. The paths chosen, each ended by a zero, in a buffer for
/// `ds5_panel_free`; NULL when the user cancelled.
uint16_t *ds5_panel(void *owner, int kind, const uint16_t *name, const uint16_t *types, const uint16_t *button, uint32_t *count);
void ds5_panel_free(uint16_t *paths);

#endif
