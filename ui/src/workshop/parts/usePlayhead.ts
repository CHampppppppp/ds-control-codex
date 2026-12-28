import { useEffect, useState } from 'react'

/** A display clock; audio timing and playback remain native. Replacing or stopping playback cancels the old clock. */
export function usePlayhead() {
  const [playhead, seek] = useState(0)
  const [playback, setPlayback] = useState<{ from: number; seconds: number; at: number } | null>(null)
  useEffect(() => {
    if (!playback) return
    const update = () => {
      const elapsed = Math.min(playback.seconds, (Date.now() - playback.at) / 1000)
      seek(playback.from + elapsed)
      if (elapsed >= playback.seconds) setPlayback(null)
    }
    const timer = window.setInterval(update, 40)
    return () => window.clearInterval(timer)
  }, [playback])
  return { playhead, seek, playing: !!playback,
    start: (from: number, seconds: number) => { seek(from); setPlayback(seconds > 0 ? { from, seconds, at: Date.now() } : null) },
    stop: () => setPlayback(null) }
}
