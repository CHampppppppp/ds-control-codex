// blocks-bench-lab: an area on the slab (a big title, a big reading, a curve drawn straight on the slab), the
// confirmation's stage in the middle of the slab, and the full screen (opened from a button; Esc / ○ comes back).
import { useState } from 'react'
import * as B from '../../blocks'
import { Fit } from './slabDemo'
import { t } from '../../i18n'

const none = () => undefined
const idle = {
  active: false, sticks: { left: { x: -0.3, y: 0.4 }, right: { x: 0.1, y: -0.2 } }, triggers: { l2: 0.35, r2: 0.1 },
  inRange: { left: false, right: false, l2: false, r2: false }, progress: 0, remaining: 0, gesture: { magnitude: 0.8, tolerance: 20, band: [0.3, 0.7] as [number, number] },
}

function OnSlab() {
  B.useSlab(B.mockSlabs.settings)
  return <div className="sc-stage-on-slab">
    <B.SlabPanel title="音圈曲线" reading="72%" hint="按住 ✕ 拖动一个点" foot={<B.Button onClick={none}>试听</B.Button>}>
      <B.Sheet><svg className="sc-stage-curve" viewBox="0 0 400 140" role="img" aria-label="曲线"><polyline points="0,130 80,100 160,40 240,60 320,20 400,30" /></svg></B.Sheet>
    </B.SlabPanel>
  </div>
}
function Centred() {
  B.useSlab(B.centredSlab(B.mockFrame))
  return <div className="sc-stage-centred">
    <B.PhysicalConfirmPad stage state={idle} onCancel={none} title={t('lab.confirm.trial.title')} actions={<B.Button kind="primary" onClick={none}>{t('lab.confirm.start.action')}</B.Button>} />
  </div>
}

export function StageDemo() {
  const [full, setFull] = useState(false)
  return <div className="sc-moments">
    <B.SlabProvider><Fit><B.Slab /><OnSlab /></Fit></B.SlabProvider>
    <B.SlabProvider><Fit><B.Slab /><Centred /></Fit></B.SlabProvider>
    <B.Inline spread><B.Notice>{t('lab.air.waiting.status')}</B.Notice><B.Button onClick={() => setFull(true)}>{t('lab.full.action')}</B.Button></B.Inline>
    {full && <B.FullScreen label={t('lab.air.name')} onClose={() => setFull(false)}
      bar={<B.Inline spread><B.Notice>{t('lab.air.waiting.status')}</B.Notice><B.Button onClick={() => setFull(false)}>{t('lab.full.exit.action')}</B.Button></B.Inline>}>
      <div className="sc-stage-scene" />
    </B.FullScreen>}
  </div>
}
