// TASTE-202: the slab in the showcase. A page frame of the mock's size (1180 × 684), scaled to fit; the three pages of
// the mock plus one without a slab. The thin marks are what `useSlabGeometry()` exposes: both edges and the pivot.
import { useLayoutEffect, useRef, useState } from 'react'
import * as B from '../../blocks'
import { mockFrame, mockSlabs, type SlabSpec } from '../../blocks'

const pages = { keys: ['键位', mockSlabs.keys], wheel: ['装备栏', mockSlabs.wheel], settings: ['设置', mockSlabs.settings], memo: ['随手记（无板）', null] } as const
type PageId = keyof typeof pages

function Page({ spec }: { spec: SlabSpec | null }) {
  B.useSlab(spec)
  const g = B.useSlabGeometry()
  if (!g) return null
  const { width, height } = g.frame
  return <svg className="sc-slab-marks" viewBox={`0 0 ${width} ${height}`} aria-hidden="true">
    {g.left.shown && <line x1={g.left.top} y1={0} x2={g.left.bottom} y2={height} />}
    {g.right.shown && <line x1={g.right.top} y1={0} x2={g.right.bottom} y2={height} />}
    <line className="sc-slab-pivot" x1={0} y1={g.at} x2={width} y2={g.at} />
  </svg>
}

/** Scales the fixed-size page to the width it is given, so the showcase never scrolls sideways. */
export function Fit({ children }: { children: React.ReactNode }) {
  const outer = useRef<HTMLDivElement>(null)
  const [k, setK] = useState(1)
  useLayoutEffect(() => {
    const element = outer.current
    if (!element) return
    const measure = () => setK(Math.min(1, element.clientWidth / mockFrame.width))
    measure()
    const watch = new ResizeObserver(measure); watch.observe(element)
    return () => watch.disconnect()
  }, [])
  return <div ref={outer} className="sc-fit" style={{ height: mockFrame.height * k }}>
    <div className="sc-slab-page" style={{ width: mockFrame.width, height: mockFrame.height, transform: `scale(${k})` }}>{children}</div>
  </div>
}

export function SlabDemo() {
  const [page, setPage] = useState<PageId>('keys')
  return <div className="sc-slab">
    <B.Segmented label="哪一页" options={(Object.keys(pages) as PageId[]).map(id => ({ value: id, label: pages[id][0].replace('（无板）', '') }))} value={page} onChange={setPage} />
    <B.SlabProvider>
      <Fit><B.Slab /><Page spec={pages[page][1]} /></Fit>
    </B.SlabProvider>
  </div>
}
