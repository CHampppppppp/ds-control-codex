// XP-118: the measures the dictionary tests import (ui/src/i18n/variants.test.ts).
export type Limits = Record<'action' | 'label' | 'title' | 'hint' | 'status' | 'error' | 'question' | 'other', number>
export const limitsBy: Record<string, Limits>
export function width(text: string): number
export function limitOf(key: string, limits: Limits): number
