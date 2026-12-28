// CFG-SETUP: export the whole Setup or one app's Profile with their assets, import with a preview, restore a backup.
// TASTE-511: in 设置 it is the 配置 group of 通用 (option rows), no longer a card of buttons.
// The App does the files and the checks (AppBridge+Setup.swift) and plays each step's voice-coil cue; this page asks,
// shows what would change, and confirms. Buttons and the dialog are plain focusable controls, so the controller
// (PADUI) walks them like any other: ✕ presses, ○ / Esc closes the dialog, △ is the dialog's 导入.
import { useEffect, useRef, useState } from 'react'
import { Download, Upload } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import type { SetupBackup, SetupPreview } from '../contracts/setup'
import { useBridge } from '../workshop/bridge'
import { Button, Hint, Inline, LayerRow, Moment, Notice, OpenRow, OptionGroup, Rows, type ContextItem } from '../blocks'
import { about, layerItem } from '../settings/context'
import { previewLines, setupRequest, size, when } from './setup'
import './setup.css'
import { t } from '../i18n'

type Model = Pick<DSControlModel, 'appName' | 'dirty' | 'reread'>
const message = (error: unknown) => error instanceof Error ? error.message : String(error)

/** Shared state of one place that exports and imports: the preview being looked at and the last outcome. */
export function useSetup(model: Model) {
  const client = useBridge()
  const [preview, setPreview] = useState<SetupPreview | null>(null)
  const [status, setStatus] = useState('')
  const [busy, setBusy] = useState(false)
  const [backups, setBackups] = useState<SetupBackup[] | null>(null)
  const mounted = useRef(true)
  // Set on every mount: StrictMode (development) mounts, cleans up and mounts again, and a ref that only went false
  // left every action greyed out (busy) after the first one (TASTE-518).
  useEffect(() => { mounted.current = true; return () => { mounted.current = false } }, [])
  const run = async (work: () => Promise<void>) => {
    if (busy) return
    setBusy(true)
    try { await work() } catch (error) { if (mounted.current) setStatus(message(error)) } finally { if (mounted.current) setBusy(false) }
  }
  return {
    preview, status, busy, backups,
    exportSetup: (format: 'zip' | 'folder') => run(async () => {
      const result = await setupRequest(client, 'setupExport', { kind: 'setup', format, name: t('setup.export.name') })
      if (result.saved) setStatus(t('setup.export.done.status', { file: result.file ?? '' }))
    }),
    exportProfile: (app: string) => run(async () => {
      const result = await setupRequest(client, 'setupExport', { kind: 'profile', format: 'zip', app, name: model.appName(app) })
      if (result.saved) setStatus(t('setup.export.profile.status', { name: model.appName(app), file: result.file ?? '' }))
    }),
    open: () => run(async () => {
      const result = await setupRequest(client, 'setupOpen', {})
      if (result.preview) { setStatus(''); setPreview(result.preview) }
    }),
    loadBackups: () => run(async () => { setBackups((await setupRequest(client, 'setupBackups', {})).backups) }),
    restore: (id: string) => run(async () => { setStatus(''); setPreview((await setupRequest(client, 'setupRestore', { id })).preview) }),
    cancel: () => {
      if (preview) void setupRequest(client, 'setupCancel', { token: preview.token }).catch(() => undefined)
      setPreview(null)
    },
    confirm: () => run(async () => {
      if (!preview) return
      const restoring = preview.kind === 'backup'
      try {
        const result = await setupRequest(client, 'setupImport', { token: preview.token })
        setPreview(null)
        await model.reread()
        setStatus(restoring ? t('setup.restore.done.status', { time: when(preview.backup ?? ''), backup: when(result.backup) }) : t('setup.import.done.status', { name: preview.name, backup: when(result.backup) }))
        setBackups(null)
      } catch (error) { setPreview(null); throw error }
    }),
  }
}
export type SetupModel = ReturnType<typeof useSetup>

/** The preview: what would change, and the one button that does it. */
export function SetupPreviewDialog({ setup, model }: { setup: SetupModel; model: Model }) {
  const preview = setup.preview
  if (!preview) return null
  const title = preview.kind === 'backup' ? t('setup.restore.title', { time: when(preview.backup ?? preview.createdAt) })
    : preview.kind === 'profile' ? t('setup.import.profile.title', { name: preview.name }) : t('setup.import.title', { name: preview.name })
  const blocked = model.dirty ? t('setup.import.dirty.error') : null
  // TASTE-520: a moment — what is about to happen as the big word, the question as its sentence.
  return <Moment label={t('setup.preview.title')} title={preview.kind === 'backup' ? t('trash.restore.action') : t('setup.import.action')} sentence={title} onClose={setup.cancel}>
    {preview.createdAt && preview.kind !== 'backup' && <Hint>{t('setup.preview.exported.status', { time: when(preview.createdAt) })}</Hint>}
    <ul className="setup-preview-lines">{previewLines(preview, model.appName).map(line => <li key={line}>{line}</li>)}</ul>
    <Notice tone="error">{blocked}</Notice>
    <Inline>
      <Button size="default" autoFocus onClick={setup.cancel}>{t('action.cancel.action')}</Button>
      <Button size="default" kind="primary" data-pad-primary="" disabled={!!blocked || setup.busy} data-pad-reason={blocked ?? undefined} onClick={() => void setup.confirm()}>
        {preview.kind === 'backup' ? t('trash.restore.action') : t('setup.import.action')}
      </Button>
    </Inline>
  </Moment>
}

/** Profile bar: export this app's Profile (with its macros, effects and assets) as a zip. */
export function ProfileExportButton({ model, app }: { model: Model; app: string }) {
  const setup = useSetup(model)
  return <>
    <Button size="default" disabled={setup.busy} title={t('setup.export.profile.hint')} icon={<Upload size={14} aria-hidden="true" />} onClick={() => void setup.exportProfile(app)}>{t('setup.export.action')}</Button>
    {setup.status && <span className="setup-status" role="status">{setup.status}</span>}
  </>
}

/** Profile bar: import a Setup or a Profile package (folder or zip), with the preview first. */
export function SetupImportButton({ model }: { model: Model }) {
  const setup = useSetup(model)
  return <>
    <Button size="default" disabled={setup.busy} icon={<Download size={14} aria-hidden="true" />} onClick={() => void setup.open()}>{t('action.import.action')}</Button>
    {setup.status && <span className="setup-status" role="status">{setup.status}</span>}
    <SetupPreviewDialog setup={setup} model={model} />
  </>
}

/** TASTE-511: the context panel's items of the 配置 group (设置 › 通用). */
export const setupItems = (): Record<string, ContextItem> => ({
  'setup.export.zip': { about: about('setup.export.zip') },
  'setup.export.folder': { about: about('setup.export.folder') },
  'setup.import': { about: about('setup.import') },
  'setup.backups': layerItem('setup.backups'),
  'setup.legacy': { about: about('setup.legacy') },
})

/** The backups taken before each import or restore, read when this layer opens. */
function SetupBackups({ setup }: { setup: SetupModel }) {
  const { loadBackups } = setup
  useEffect(() => { if (!setup.backups) void loadBackups() }, [setup.backups, loadBackups])
  // TASTE-518: one row per backup (when · how much); the row restores it through the same preview moment.
  return !setup.backups ? <Hint>{t('setup.loading.status')}</Hint>
    : !setup.backups.length ? <Moment compact label={t('setup.backups.empty.title')} title={t('setup.backups.empty.title')} sentence={t('setup.backups.empty.hint')} />   // TASTE-521
    : <Rows label={t('setup.backups.label')}>{setup.backups.map(backup =>
        <OpenRow key={backup.id} title={when(backup.id)} value={t('setup.backups.entry.status', { count: backup.assets, size: size(backup.bytes) })}
          disabled={setup.busy} onOpen={() => void setup.restore(backup.id)} />)}</Rows>
}

/**
 * Settings › 通用 › 配置 (TASTE-511, inside an 「选项 + 情境」 page): the whole Setup out (zip, folder) and in, the backups
 * one layer in. What happened last is said under the group. (The old JSON import is in the page's 「不常用」.)
 */
export function SetupPanel({ model }: { model: Model }) {
  const setup = useSetup(model)
  return <OptionGroup title={t('setup.title')}>
    <OpenRow setting="setup.export.zip" title={t('setup.export.zip.action')} disabled={setup.busy} onOpen={() => void setup.exportSetup('zip')} />
    <OpenRow setting="setup.export.folder" title={t('setup.export.folder.action')} disabled={setup.busy} onOpen={() => void setup.exportSetup('folder')} />
    <OpenRow setting="setup.import" title={t('action.import.action')} disabled={setup.busy} onOpen={() => void setup.open()} />
    <LayerRow setting="setup.backups" title={t('setup.backups.action')}><SetupBackups setup={setup} /></LayerRow>
    <Notice>{setup.status}</Notice>
    <SetupPreviewDialog setup={setup} model={model} />
  </OptionGroup>
}
