// TASTE-515 · 实验室全屏。The 3D scene's own element, made once and moved into whichever frame shows it (on the page, or
// full screen), so going full screen keeps the scene — its strokes, its dice — instead of building a new one. The scene
// itself (scene.ts, dice/view.ts) is not touched: it is handed this element and follows its size (core/stage.ts).
import { useCallback, useState } from 'react'
import { Maximize2, Minimize2 } from 'lucide-react'
import { Button } from '../blocks'
import type { LabContext } from './registry'
import { t } from '../i18n'

/** The scene's own element (see above). */
export function useStageHost(): { host: HTMLDivElement; frame: (node: HTMLDivElement | null) => void } {
  const [host] = useState(() => { const element = document.createElement('div'); element.className = 'lab-stage'; return element })
  const frame = useCallback((node: HTMLDivElement | null) => { if (node && host.parentElement !== node) node.prepend(host) }, [host])
  return { host, frame }
}

/** TASTE-515: into and out of full screen (the bottom bar stays; the top bar and the tabs give way). */
export function FullButton({ full, setFull }: Pick<LabContext, 'full' | 'setFull'>) {
  return <Button icon={full ? <Minimize2 size={14} aria-hidden="true" /> : <Maximize2 size={14} aria-hidden="true" />} onClick={() => setFull(!full)}>
    {full ? t('lab.full.exit.action') : t('lab.full.action')}
  </Button>
}
