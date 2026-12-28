// Design MEMO-RICH R1–R3, R6, R7: the note text editor shared by the review window and the notes tab, built like
// GitHub's comment box: a plain textarea (typing, pasting text, the input method and the pad stay native), GitHub's own
// Markdown toolbar, and Write / Preview tabs. Files come from the app: the page only says where (a drop or the
// toolbar's paperclip), the app stores them in 图片/ or 附件/ and answers the Markdown to insert.
import '@github/markdown-toolbar-element'
import { useEffect, useId, useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { Bold, Code, Heading, Italic, Link, List, ListOrdered, Paperclip, Quote } from 'lucide-react'
import { IconButton, Notice, Segmented, Sheet } from '../blocks'
import { previewHTML } from '../core/markdownPreview'
import { t } from '../i18n'

declare module 'react' {
  namespace JSX { interface IntrinsicElements { 'markdown-toolbar': { for: string; class?: string; children?: ReactNode } } }
}

export type FileSource = 'drop' | 'file'
interface Props {
  label: string
  value: string
  onChange: (value: string) => void
  /** Answers one Markdown line per stored file (`![](图片/…)`, `[name](附件/…)`), or null when the app turned it down. */
  addFiles: (source: FileSource) => Promise<string[] | null>
  minHeight?: number
  /** MP-01 (design.md §3.16.3): only the sheet to write Markdown on — no Write / Preview, no format toolbar; a round
   *  paperclip in the sheet's lower right adds files. The sheet fills the height it is given (随手记's panel). */
  plain?: boolean
  /** With `plain`: what stands on the sheet's lower edge, left of the paperclip (随手记's panel: the tags). */
  foot?: ReactNode
}

const tools: [style: string, label: string, icon: ReactNode][] = [
  ['header-3', t('markdown.heading.name'), <Heading size={15} />], ['bold', t('markdown.bold.name'), <Bold size={15} />], ['italic', t('markdown.italic.name'), <Italic size={15} />],
  ['unordered-list', t('markdown.bullets.name'), <List size={15} />], ['ordered-list', t('markdown.numbers.name'), <ListOrdered size={15} />],
  ['quote', t('markdown.quote.name'), <Quote size={15} />], ['code', t('markdown.code.name'), <Code size={15} />], ['link', t('markdown.link.name'), <Link size={15} />],
]
const empty: Record<FileSource, string> = { drop: t('markdown.drop.error'), file: '' }

/**
 * MP-01: how high the plain sheet's writing box is — whole lines only, so its lower edge always falls between two lines
 * and no line shows cut in half against what stands on the sheet's lower edge (the tags). `room` is what the sheet leaves
 * above its foot; the spare pixels stay empty above the foot. At least one line.
 */
export function wholeLines(room: number, line: number, top: number, bottom: number): number {
  if (!(line > 0)) return Math.max(0, room)
  return top + bottom + Math.max(1, Math.floor((room - top - bottom) / line)) * line
}

/** Types `text` at the cursor the way the keyboard would, so ⌘Z undoes it; jsdom and old engines get a plain edit. */
function type(field: HTMLTextAreaElement, text: string) {
  field.focus()
  if (document.execCommand?.('insertText', false, text)) return
  field.setRangeText(text, field.selectionStart, field.selectionEnd, 'end')
  field.dispatchEvent(new Event('input', { bubbles: true }))
}

export function MarkdownEditor({ label, value, onChange, addFiles, minHeight = 180, plain, foot }: Props) {
  const id = useId(), field = useRef<HTMLTextAreaElement>(null)
  const latest = useRef({ onChange, addFiles }); latest.current = { onChange, addFiles }
  const [preview, setPreview] = useState(false), [note, setNote] = useState('')

  async function insert(source: FileSource) {
    const lines = await latest.current.addFiles(source)
    if (!lines || !field.current) return
    setNote(lines.length ? '' : empty[source])
    if (lines.length) type(field.current, lines.join('\n'))
  }
  useEffect(() => {
    // The toolbar edits the textarea itself, which React's change tracking would miss, so every edit is read here.
    const box = field.current!
    const input = () => latest.current.onChange(box.value)
    const over = (event: DragEvent) => { if (event.dataTransfer?.types.includes('Files')) event.preventDefault() }
    const drop = (event: DragEvent) => { if (!event.dataTransfer?.files.length) return; event.preventDefault(); void insert('drop') }
    box.addEventListener('input', input); box.addEventListener('dragover', over); box.addEventListener('drop', drop)
    return () => { box.removeEventListener('input', input); box.removeEventListener('dragover', over); box.removeEventListener('drop', drop) }
  }, [])
  useEffect(() => { if (field.current && field.current.value !== value) field.current.value = value }, [value])
  // MP-01: the plain sheet's writing box is a whole number of lines high, refitted whenever the sheet changes size.
  useLayoutEffect(() => {
    const box = field.current, paper = box?.parentElement
    if (!plain || !box || !paper) return
    const fit = () => {
      const style = getComputedStyle(box), foot = paper.querySelector<HTMLElement>('.memo-editor-foot')
      const room = paper.clientHeight - (foot?.offsetHeight ?? 0)
      box.style.height = `${wholeLines(room, parseFloat(style.lineHeight), parseFloat(style.paddingTop) || 0, parseFloat(style.paddingBottom) || 0)}px`
    }
    fit()
    if (typeof ResizeObserver === 'undefined') return
    const observer = new ResizeObserver(fit)
    observer.observe(paper)
    return () => observer.disconnect()
  }, [plain])

  const attach = (round?: boolean) => <IconButton round={round} label={t('markdown.attach.label')} icon={<Paperclip size={15} />} onClick={() => void insert('file')} />
  return <div className="memo-editor" data-plain={plain ? '' : undefined}>
    {!plain && <div className="memo-editor-bar">
      <Segmented label={t('markdown.view.label', { label })} value={preview ? 'preview' : 'edit'} onChange={next => setPreview(next === 'preview')}
        options={[{ value: 'edit', label: t('markdown.edit.name') }, { value: 'preview', label: t('markdown.preview.name') }]} />
      {!preview && <markdown-toolbar for={id} class="memo-editor-tools">
        {tools.map(([style, name, icon]) => <IconButton key={style} data-md-button={style} label={name} icon={icon} />)}
        {attach()}
      </markdown-toolbar>}
    </div>}
    {/* R3-04: on the slab or in a drawer the text is on a sheet (片); on the ground it is as before. MP-01 `plain`: the
        sheet is the paper itself, the paperclip in its lower right. */}
    <Sheet tight className={plain ? 'memo-editor-paper' : undefined}>
      <textarea ref={field} id={id} className="memo-editor-source" aria-label={label} defaultValue={value} spellCheck={false} hidden={preview && !plain} style={{ minHeight }} />
      {preview && !plain && <div className="memo-editor-preview" aria-label={t('markdown.preview.label', { label })} style={{ minHeight }} dangerouslySetInnerHTML={{ __html: previewHTML(value) }} />}
      {plain && <span className="memo-editor-foot">{foot}<span className="memo-editor-attach">{attach(true)}</span></span>}
    </Sheet>
    <Notice>{note}</Notice>
  </div>
}
