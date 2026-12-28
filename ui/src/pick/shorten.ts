/** The longest cut of `text` that `fits`: from its end, or from its middle (a step's verb and its end both count). */
export function shorten(text: string, cut: 'end' | 'middle', fits: (text: string) => boolean): string {
  if (fits(text)) return text
  const all = [...text]
  // A name that was shortened before is cut further where it was cut, so there is one "…".
  const gap = cut === 'middle' ? all.indexOf('…') : -1
  const head = gap < 0 ? all : all.slice(0, gap), rest = gap < 0 ? all : all.slice(gap + 1)
  const cutTo = (count: number) => {
    const tail = cut === 'middle' ? Math.min(Math.floor(count / 2), rest.length) : 0
    return `${head.slice(0, count - tail).join('').trimEnd()}…${tail ? rest.slice(-tail).join('').trimStart() : ''}`
  }
  let low = 1, high = all.length
  while (low < high) {
    const middle = Math.ceil((low + high) / 2)
    if (fits(cutTo(middle))) low = middle; else high = middle - 1
  }
  return cutTo(low)
}
