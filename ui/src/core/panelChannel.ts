// The channel between a small window's page (the note panel, AIDA) and its window, the same on both systems.
const host = window as unknown as {
  webkit?: { messageHandlers?: { memoEditor?: { postMessage(message: unknown): Promise<unknown> } } }
  chrome?: { webview?: { postMessage(message: unknown): void } }
  __dsMemoReply?: (id: number, value: unknown, error: string | null) => void
}
const handler = host.webkit?.messageHandlers?.memoEditor, view = host.chrome?.webview
// WebView2 answers no message by itself: each carries a number, and the panel answers with it (WindowsPageWindows.swift).
const waiting = new Map<number, { resolve: (value: unknown) => void; reject: (error: Error) => void }>()
let last = 0
const ask = (message: unknown) => new Promise<unknown>((resolve, reject) => {
  waiting.set(++last, { resolve, reject })
  view?.postMessage({ channel: 'memoEditor', id: last, message })
})
if (!handler && view) host.__dsMemoReply = (id, value, error) => {
  const asked = waiting.get(id)
  waiting.delete(id)
  if (error === null) asked?.resolve(value)
  else asked?.reject(new Error(error))
}
/** Asks the window; answers with its reply (null in the preview, where there is none). */
export const post = async (message: unknown): Promise<unknown> => handler ? handler.postMessage(message) : view ? ask(message) : null
/** Tells the window something that has no answer. */
export function say(message: unknown): void {
  if (handler) handler.postMessage(message).catch(() => {})
  else view?.postMessage({ channel: 'memoEditor', id: 0, message })
}
