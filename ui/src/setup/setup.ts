// CFG-SETUP: the page side of exporting and importing a Setup or a Profile with its assets.
import type { BridgeClient } from '../bridge'
import type { SetupCommands, SetupPreview } from '../contracts/setup'
import { t } from '../i18n'

/** A typed setup command. */
export function setupRequest<K extends keyof SetupCommands>(client: BridgeClient, type: K, payload: SetupCommands[K]['payload']): Promise<SetupCommands[K]['result']> {
  return client.request<SetupCommands[K]['result']>(type, payload)
}

/** What the configuration's top-level blocks are called on the page. */
export const blockLabels: Record<string, string> = {
  base: t('setup.block.base.name'), macro: t('setup.block.macro.name'), macros: t('setup.block.macros.name'), triggers: t('setup.block.triggers.name'), returnGuard: t('setup.block.returnGuard.name'), parameters: t('setup.block.parameters.name'),
  slashText: t('setup.block.slashText.name'), atText: t('setup.block.atText.name'), handBack: t('setup.block.handBack.name'), wheel: t('setup.block.wheel.name'), haptics: t('setup.block.haptics.name'), light: t('setup.block.light.name'),
  triggerEffects: t('setup.block.triggerEffects.name'), triggerUses: t('setup.block.triggerUses.name'), dictation: t('setup.block.dictation.name'), appearance: t('setup.block.appearance.name'), handBackRules: t('setup.block.handBackRules.name'),
  input: t('setup.block.input.name'), reminders: t('setup.block.reminders.name'),
}
export const blockLabel = (key: string) => blockLabels[key] ?? key

export function size(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`
}
/** `20261124-153000` (a backup's id) or an ISO time, as local `2026-11-24 15:30`. */
export function when(value: string): string {
  const id = /^(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})/.exec(value)
  if (id) return `${id[1]}-${id[2]}-${id[3]} ${id[4]}:${id[5]}`
  const date = new Date(value)
  if (Number.isNaN(date.getTime())) return value
  const pad = (n: number) => String(n).padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`
}

/** The preview as lines a person reads before confirming. `appName` turns bundle ids into names. */
export function previewLines(preview: SetupPreview, appName: (id: string) => string = id => id): string[] {
  const lines: string[] = []
  const names = (ids: string[]) => ids.map(appName).join(t('list.separator.label'))
  if (preview.kind === 'profile') {
    lines.push(preview.replacesProfile ? t('setup.preview.replaceProfile.status', { name: appName(preview.app ?? '') }) : t('setup.preview.addProfile.status', { name: appName(preview.app ?? '') }))
  } else {
    lines.push(preview.blocks.length ? t('setup.preview.blocks.status', { blocks: preview.blocks.map(blockLabel).join(t('list.separator.label')) }) : t('setup.preview.noChange.status'))
    if (preview.apps.added.length) lines.push(t('setup.preview.added.status', { names: names(preview.apps.added) }))
    if (preview.apps.changed.length) lines.push(t('setup.preview.changed.status', { names: names(preview.apps.changed) }))
    if (preview.apps.removed.length) lines.push(t('setup.preview.removed.status', { names: names(preview.apps.removed) }))
  }
  if (preview.kind === 'profile' && preview.blocks.length) lines.push(t('setup.preview.also.status', { blocks: preview.blocks.map(blockLabel).join(t('list.separator.label')) }))
  lines.push(t('setup.preview.assets.status', { count: preview.assets, size: size(preview.bytes) }))
  if (preview.replacedAssets?.length) lines.push(t('setup.preview.replaced.status', { names: preview.replacedAssets.join(t('list.separator.label')) }))
  for (const item of preview.renamed ?? []) lines.push(t('setup.preview.renamed.status', { from: item.from, to: item.to }))
  if (preview.reused?.length) lines.push(t('setup.preview.reused.status', { names: preview.reused.join(t('list.separator.label')) }))
  lines.push(preview.kind === 'backup' ? t('setup.preview.backupFirst.status') : t('setup.preview.importBackup.status'))
  return lines
}
