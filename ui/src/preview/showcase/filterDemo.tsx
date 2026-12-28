// FILTER: 滤镜台 — one controller on the slab, the chain as chips (the order they are switched on is the chain's
// order) and each step's numbers. The theme is the showcase bar's. Preview only; the filters' names come from
// the dictionary (`filter.<id>.name`).
import { useEffect, useRef, useState } from 'react'
import * as B from '../../blocks'
import { Fit } from './slabDemo'
import { DualSenseScene } from '../../components/DualSenseScene'
import { currentChain, setCurrentChain, subscribeChain } from '../../filter/current'
import { filterDefs } from '../../filter/passes'
import { t } from '../../i18n'
import { filterIds, filterNameKeys, filterParams, paramOf, type Chain, type FilterId } from '../../filter/model'
import { setDegrade } from '../../theme/degrade'
import { nativeBridge } from '../../bridge'

// The controller scene follows the native window's activity; in the browser there is none, so it is always on.
nativeBridge.setActivity(true, 1)

/** Read at render, so a language switch shows at once. */
const nameOf = (id: FilterId): string => t(filterNameKeys[id])
const paramNames: Record<string, string> = { size: '块', levels: '色阶', cell: '格', ink: '墨线', dots: '网点', radius: '笔触', swirl: '旋', light: '光' }
const none = () => undefined
const noInputs = new Set<never>()
const subscribeNothing = () => () => undefined

function useChain(): Chain {
  const [chain, setChain] = useState(currentChain)
  useEffect(() => subscribeChain(setChain), [])
  return chain
}

function Controller() {
  B.useSlab(B.centredSlab(B.mockFrame, 720))
  const values = useRef({})
  return <div className="sc-filter-stage">
    <DualSenseScene selectedInput={null} activeValuesRef={values} subscribeActiveValues={subscribeNothing}
      availableInputs={[]} mappedInputs={noInputs} onSelect={none} onDeselect={none} />
  </div>
}

/** The picture on the stage's canvas now, read before the frame is shown (a callback after the stage's own in the same frame). */
const grab = (): Promise<Uint8ClampedArray> => new Promise(resolve => requestAnimationFrame(() => {
  const gl = document.querySelector<HTMLCanvasElement>('.sc-filter-stage canvas')!
  const flat = document.createElement('canvas')
  flat.width = gl.width; flat.height = gl.height
  const c = flat.getContext('2d')!
  c.drawImage(gl, 0, 0)
  resolve(c.getImageData(0, 0, flat.width, flat.height).data)
}))

/**
 * Step 1's check, run from the console: the picture with an empty chain, and through a chain of one pass that only copies
 * (standing in for 像素 for the moment). Both must be the same bytes: the pipeline itself changes nothing.
 */
async function identity(): Promise<{ pixels: number; differing: number; opaque: number }> {
  const kept = filterDefs.pixel, before = currentChain()
  filterDefs.pixel = { id: 'pixel', passes: [{ fragment: 'void main() { gl_FragColor = texture2D(tInput, vUv); }' }] }
  // Each switch draws one frame, and the grab reads it before it is shown: copied first, so going back to empty draws too.
  setCurrentChain([{ id: 'pixel', params: {} }]); const copied = await grab()
  setCurrentChain([]); const empty = await grab()
  if (kept) filterDefs.pixel = kept; else delete filterDefs.pixel
  setCurrentChain(before)
  let differing = 0, opaque = 0
  for (let i = 0; i < empty.length; i += 4) {
    if (empty[i + 3]) opaque++
    if (empty[i] !== copied[i] || empty[i + 1] !== copied[i + 1] || empty[i + 2] !== copied[i + 2] || empty[i + 3] !== copied[i + 3]) differing++
  }
  return { pixels: empty.length / 4, differing, opaque }
}
declare global { interface Window { __filterIdentity?: typeof identity; __filterChain?: typeof setCurrentChain } }
window.__filterIdentity = identity
window.__filterChain = setCurrentChain

export function FilterDemo() {
  const chain = useChain()
  const [lowPower, setLowPower] = useState(false)
  const ids = chain.map(step => step.id)
  const toggle = (next: FilterId[]) => setCurrentChain(next.map(id => chain.find(step => step.id === id) ?? { id, params: {} }))
  const setParam = (at: number, name: string, value: number) =>
    setCurrentChain(chain.map((step, i) => i === at ? { ...step, params: { ...step.params, [name]: value } } : step))
  return <div className="sc-moments">
    <B.SlabProvider><Fit><B.Slab /><Controller /></Fit></B.SlabProvider>
    <B.Inline label="滤镜链">
      <B.ToggleChips label="滤镜链" values={ids} onChange={toggle}
        options={filterIds.map(id => ({ value: id, label: filterDefs[id] ? nameOf(id) : `${nameOf(id)}·未做`, disabled: !filterDefs[id] }))} />
      <B.Switch label="低电量（整链关）" checked={lowPower} onChange={on => { setLowPower(on); setDegrade('lowPower', on) }} />
    </B.Inline>
    {chain.map((step, at) => <B.Inline key={step.id} label={`${at + 1}. ${nameOf(step.id)}`}>
      {Object.entries(filterParams[step.id]).map(([name, spec]) =>
        <B.Slider key={name} label={paramNames[name] ?? name} value={paramOf(step, name)} min={spec.min} max={spec.max} step={spec.step} live
          onCommit={value => setParam(at, name, value)} />)}
    </B.Inline>)}
    <B.Notice>{chain.length ? `链：${chain.map(step => nameOf(step.id)).join(' → ')}` : '空链：画面和没有滤镜时逐像素一样'}</B.Notice>
  </div>
}
