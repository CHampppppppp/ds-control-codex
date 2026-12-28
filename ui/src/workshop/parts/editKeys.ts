import { t } from '../../i18n'
// The point editors on the Workshop benches (音圈 lanes, 扳机 curve) share one key scheme and one set of hints:
// ✕ start / grab / put down · ← → pick a point (move it while grabbed) · ↑ ↓ its height · △ add · Options delete ·
// ○ done (put back while grabbed). The footer shows at most five (TASTE-207: keys are shown nowhere else).
export type HintSeparator = ';' | ','

export const editHints = {
  /** Editing, nothing grabbed. `value` is what ↑ ↓ change (调强弱 / 调音高 / 调强度). */
  edit: (value: string, separator: HintSeparator = ';') => [`lr:${t('edit.select.action')}`, `ud:${value}`, `confirm:${t('edit.grab.action')}`, `primary:${t('edit.add.action')}`, `back:${t('edit.done.action')}`].join(separator),
  /** A point grabbed: ← → moves it (`move`: 挪时间 / 挪位置). */
  grab: (move: string, value: string, separator: HintSeparator = ';') => [`lr:${move}`, `ud:${value}`, `confirm:${t('edit.drop.action')}`, `back:${t('edit.restore.action')}`].join(separator),
}
