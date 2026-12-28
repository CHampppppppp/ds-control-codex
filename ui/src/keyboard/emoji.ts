// KBD-SHIFT (B1): the floating keyboard's emoji page. The emoji are data (`emoji.json`): about 300 common ones in eight
// categories, named in the dictionary (`keyboard.floating.emoji.<id>.name`). They are not keys: the app inserts one as
// text (Unicode), past the input method. The page shows one category at a time under a recently-used row, whose list
// the app keeps on this Mac (not in config.json) and pushes with the rest of the keyboard's state.
import data from './emoji.json'

export interface EmojiSection { id: string; emoji: readonly string[] }
export const emojiSections: readonly EmojiSection[] = data.sections
/** The letters page's cap that opens the emoji page (next to 中/英). */
export const emojiCapLabel: string = data.cap
/** A row of the emoji page holds this many caps (the main block's width); a category is at most three rows. */
export const emojiColumns = 14
/** The recent row: its name, then this many. */
export const recentCount = emojiColumns - 1

/** Emoji caps take codes no Mac key has, so the pad walk and `press` treat them as caps: the recent row from
 *  `recentBase`, the open category from `sectionBase`. `emojiCapCode` is the letters page's 😊 cap. */
export const emojiCapCode = 0x100, recentBase = 0x200, sectionBase = 0x300

/** The category an emoji is in, or -1. */
export const sectionOf = (emoji: string) => emojiSections.findIndex(section => section.emoji.includes(emoji))
/** `count` per row, in rows. */
export function rowsOf<T>(items: readonly T[], count = emojiColumns): T[][] {
  return Array.from({ length: Math.ceil(items.length / count) }, (_, i) => items.slice(i * count, i * count + count))
}
