// Design VOICE R11 (S3 rework): the notes tab's player. Playback itself is native (AVAudioPlayer); this only sends commands
// and shows the state that comes back in the status push.
import { useEffect, useState } from 'react'
import { Pause, Play, RotateCcw, RotateCw } from 'lucide-react'
import { shapeCell, type MemoPlayer } from '../contracts'
import type { DSControlModel } from '../hooks/useDSControl'
import { IconButton, Select, SoundStrip } from '../blocks'
import './memo.css'
import { t } from '../i18n'

export const clock = (seconds: number) => `${Math.floor(seconds / 60)}:${String(Math.floor(seconds % 60)).padStart(2, '0')}`
export const playbackRates = [0.75, 1, 1.25, 1.5, 2]
// The strip's own seek slider is not typing: Space still plays / pauses there (12-08: 停不下来).
const editable = (target: EventTarget | null) => target instanceof HTMLElement && (target.isContentEditable || /^(TEXTAREA|SELECT)$/.test(target.tagName)
  || (target instanceof HTMLInputElement && target.type !== 'range'))

const none: number[] = []
/** Asked again a few times: a long recording may take the app longer than the page waits, and the app then has it ready. */
function useShape(model: DSControlModel, name: string): number[] {
  const [shape, setShape] = useState<{ name: string; peaks: number[] } | null>(null)
  useEffect(() => {
    let gone = false
    void (async () => {
      for (let turn = 0; turn < 6 && !gone; turn++) {
        const peaks = await model.memoShape(name)
        if (peaks) { if (!gone) setShape({ name, peaks }); return }
      }
    })()
    return () => { gone = true }
  }, [name])   // eslint-disable-line react-hooks/exhaustive-deps -- the model is new with every render
  return shape?.name === name ? shape.peaks : none
}

/** `player` is the native state when it holds this note, else null; `rate` is the speed chosen last. */
/** REC-LEVEL: the position is the shared sound strip (the recording's shape, from `memoShape`), the same running
 *  bars as while recording; the bars come when they are read, the note and its player do not wait. Until it plays, "now" is the end, as the recording was left. */
export function MemoPlayerBar({ model, name, seconds, player, rate }: { model: DSControlModel; name: string; seconds: number; player: MemoPlayer | null; rate: number }) {
  const peaks = useShape(model, name)
  const duration = player?.duration || seconds || 0, position = Math.min(player?.position ?? 0, duration), playing = !!player?.playing
  const toggle = () => void model.playMemo(name, playing ? 'pause' : 'play')
  const seek = (to: number) => void model.playMemo(name, player ? 'seek' : 'play', { position: Math.max(0, Math.min(to, duration)) })
  const jump = (by: number) => { if (player) seek(position + by) }
  // Space plays / pauses, ← / → jump 10 seconds, unless the keys are typing into a field.
  useEffect(() => {
    const key = (event: KeyboardEvent) => {
      if (editable(event.target) || event.metaKey || event.ctrlKey || event.altKey) return
      const slider = event.target instanceof HTMLInputElement   // ← → on the slider are its own steps
      if (event.key === ' ') { if (event.target instanceof HTMLButtonElement) return; toggle() }
      else if (event.key === 'ArrowLeft' && !slider) jump(-10)
      else if (event.key === 'ArrowRight' && !slider) jump(10)
      else return
      event.preventDefault()
    }
    window.addEventListener('keydown', key)
    return () => window.removeEventListener('keydown', key)
  })
  return <div className="memo-playbar" role="group" aria-label={t('player.label')}>
    <IconButton round label={t('player.back.label')} hint="←" className="memo-playbar-jump" disabled={!player} onClick={() => jump(-10)} icon={<><RotateCcw aria-hidden /><span>10</span></>} />
    <IconButton round filled label={playing ? t('player.pause.action') : t('player.play.action')} hint={t('player.play.hint')} onClick={toggle} icon={playing ? <Pause aria-hidden /> : <Play aria-hidden />} />
    <IconButton round label={t('player.forward.label')} hint="→" className="memo-playbar-jump" disabled={!player} onClick={() => jump(10)} icon={<><RotateCw aria-hidden /><span>10</span></>} />
    <SoundStrip kept overview className="memo-playbar-strip" label={t('player.position.label')} peaks={peaks} cell={shapeCell} seconds={duration}
      position={player ? position : duration} playing={playing} speed={rate} onSeek={seek} step={10} />
    <Select small label={t('player.speed.label')} value={rate} onValueChange={next => void model.playMemo(name, 'rate', { rate: Number(next) })}>
      {playbackRates.map(value => <option key={value} value={value}>{value}×</option>)}
    </Select>
  </div>
}
