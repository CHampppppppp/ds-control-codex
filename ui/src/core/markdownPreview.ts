// Design MEMO-RICH R1: the preview of a note, rendered like a GitHub comment (GFM, a new line is a line break).
// Raw HTML stays text, `![…](图片/name)` becomes the image the app serves, and no link is live (an attachment,
// `[name](附件/…)`, shows as its name).
import { Marked } from 'marked'

/** The address the app serves a note's image at (`NativeSchemeHandler`). */
export const memoImageSource = (name: string) => `dscontrol://memo/${encodeURIComponent('图片')}/${encodeURIComponent(name)}`
const imageName = /^[^/\\\s.][^/\\\s]*\.(png|jpe?g|gif|webp)$/i
const entities: Record<string, string> = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }
const escape = (text: string) => text.replace(/[&<>"']/g, c => entities[c])
const words = (href: string, inner: string) => `<span class="memo-preview-link" title="${escape(href)}">${inner}</span>`

const marked = new Marked({
  gfm: true, breaks: true, async: false,
  renderer: {
    html: ({ text }) => escape(text),
    link({ href, tokens }) { return words(href, this.parser.parseInline(tokens)) },
    image: ({ href, text }) => {
      const name = href.startsWith('图片/') ? href.slice(3) : ''
      return imageName.test(name) ? `<img src="${memoImageSource(name)}" alt="${escape(text)}" class="memo-preview-image">` : words(href, escape(text))
    },
  },
})

export const previewHTML = (markdown: string) => marked.parse(markdown) as string

