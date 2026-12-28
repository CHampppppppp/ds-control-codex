// TASTE-806: the level-and-timeline strip in its four states (静音、正常、过载、暂停), while recording and while playing,
// on 底 and on the footer colour. Demo data only: a made-up voice, deterministic so screenshots repeat.
import { LevelTimeline, type LevelState } from '../../components/level/LevelTimeline'

const slices = 140
/** Something like speech: syllables under a slow phrase envelope, quiet gaps between phrases. */
const voice = Array.from({ length: slices }, (_, i) => {
  const phrase = Math.max(0, Math.sin(i / 9.5)) ** 0.6
  const syllable = 0.45 + 0.55 * Math.abs(Math.sin(i * 1.7) * Math.cos(i * 0.37))
  return Math.min(0.9, phrase * syllable * 0.85 + 0.02)
})
const loud = voice.map((v, i) => (i > 40 && i < 70 ? Math.min(1, v * 1.9) : v))
const quiet = voice.map(() => 0.01)

const states: { state: LevelState; name: string; peaks: number[] }[] = [
  { state: 'silent', name: '静音', peaks: quiet },
  { state: 'normal', name: '正常', peaks: voice },
  { state: 'clipping', name: '过载', peaks: loud },
  { state: 'paused', name: '暂停', peaks: voice },
]

export function LevelDemo() {
  return <div className="sc-levels">
    {(['record', 'play'] as const).map(mode => <div key={mode} className="sc-level-group">
      <h3>{mode === 'record' ? '录音（右边还没有）' : '回放（右边是没放到的部分）'}</h3>
      {states.map(({ state, name, peaks }) => <figure key={state} className="sc-cell" data-sc-state={name}>
        <figcaption>{name}</figcaption>
        <LevelTimeline peaks={peaks} state={state} mode={mode} position={mode === 'record' ? 0.62 : 0.35} elapsed={mode === 'record' ? 24 : 25} total={mode === 'play' ? 72 : undefined} />
      </figure>)}
    </div>)}
    <div className="sc-level-bar">
      <figcaption>底栏色上（随手记面板、浮层）</figcaption>
      <LevelTimeline peaks={voice} state="normal" mode="record" position={0.62} elapsed={24} surface="bar" />
      <LevelTimeline peaks={loud} state="clipping" mode="play" position={0.5} elapsed={36} total={72} surface="bar" />
    </div>
  </div>
}
