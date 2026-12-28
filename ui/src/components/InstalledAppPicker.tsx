import { useEffect, useState } from 'react'
import { AppWindow, Search } from 'lucide-react'
import type { DSControlModel } from '../hooks/useDSControl'
import { Button, Drawer, Hint, Inline, Moment, TextField } from '../blocks'
import './binding-cards.css'
import { t } from '../i18n'

/** Searchable list of this Mac's installed apps; `used` ones are shown but cannot be picked again. */
export function InstalledAppPicker({ model, title, note, used, onPick, onClose }: {
  model: DSControlModel; title: string; note?: string; used: string[]; onPick: (app: string) => void; onClose: () => void
}) {
  const [search, setSearch] = useState('')
  const [loading, setLoading] = useState(true)
  const load = async (refresh = false) => { setLoading(true); await model.listApplications(refresh); setLoading(false) }
  useEffect(() => { void load() }, []) // eslint-disable-line react-hooks/exhaustive-deps
  const query = search.toLocaleLowerCase()
  const matches = model.applications.filter(app => `${app.name} ${app.id} ${app.path}`.toLocaleLowerCase().includes(query))
  // TASTE-520: an edit drawer; ○, Esc or a click beside it closes it.
  return <Drawer title={title} onClose={onClose} initialFocus="input">
    <Inline><Button disabled={loading} onClick={() => void load(true)}>{t('apps.picker.refresh.action')}</Button></Inline>
    {note && <Hint>{note}</Hint>}
    <TextField live autoFocus label={t('apps.picker.search.label')} value={search} onCommit={setSearch} placeholder={t('apps.picker.search.label')} icon={<Search size={15} aria-hidden="true" />} />
    <ul className="app-picker-list" aria-label={t('apps.picker.list.label')}>
      {loading && <li><Hint>{t('apps.picker.loading.status')}</Hint></li>}
      {!loading && matches.map(app => {
        const taken = used.includes(app.id)
        return <li key={app.id}><Button kind="quiet" className="app-picker-app" disabled={taken} onClick={() => onPick(app.id)}>
          <span className="scene-app-icon"><AppWindow size={19} aria-hidden="true" /></span>
          <span className="app-picker-name"><strong>{app.name}</strong><small>{app.path}</small></span>
          <span className="app-picker-state">{taken ? t('apps.picker.added.status') : t('action.add.action')}</span>
        </Button></li>
      })}
      {!loading && !matches.length && <li>{/* TASTE-521 */}<Moment compact label={t('apps.picker.empty.title')} title={t('apps.picker.empty.title')} sentence={t('apps.picker.empty.status')} /></li>}
    </ul>
  </Drawer>
}
