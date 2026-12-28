import { describe, expect, it } from 'vitest'
import { memoImageSource, previewHTML } from './markdownPreview'

// Design MEMO-RICH R1: the preview renders Markdown like a GitHub comment, shows the note's own images,
// keeps raw HTML as text and never makes a live link.
describe('note preview', () => {
  const image = (name: string, alt = '') => `<img src="${memoImageSource(name)}" alt="${alt}" class="memo-preview-image">`
  it.each([
    ['a heading', '# 标题', '<h1>标题</h1>'],
    ['bold and a list', '**重点**\n\n- 一\n- 二', '<p><strong>重点</strong></p>\n<ul>\n<li>一</li>\n<li>二</li>\n</ul>'],
    ['a line break stays a line break', '第一行\n第二行', '<p>第一行<br>第二行</p>'],
    ['an image in 图片/', '![截图](图片/20261119-1.png)', `<p>${image('20261119-1.png', '截图')}</p>`],
    ['an image outside 图片/ is only its words', '![远处](https://x.example/a.png)', '<p><span class="memo-preview-link" title="https://x.example/a.png">远处</span></p>'],
    ['a non-image file is only its words', '![a](图片/a.md)', '<p><span class="memo-preview-link" title="图片/a.md">a</span></p>'],
    ['an attachment shows as its name', '[季度 报告.pdf](附件/季度-报告.pdf)', '<p><span class="memo-preview-link" title="附件/季度-报告.pdf">季度 报告.pdf</span></p>'],
    ['a link stays text', '[文档](https://x.example)', '<p><span class="memo-preview-link" title="https://x.example">文档</span></p>'],
    ['a javascript: link is not a link', '[点](javascript:alert(1))', '<p><span class="memo-preview-link" title="javascript:alert(1)">点</span></p>'],
    ['raw HTML stays text', '<img src=x onerror=alert(1)>', '&lt;img src=x onerror=alert(1)&gt;'],
    ['a script block stays text', '<script>alert(1)</script>', '&lt;script&gt;alert(1)&lt;/script&gt;'],
    ['quotes in a title are escaped', '[x](https://a.example/"><b>)', '<p><span class="memo-preview-link" title="https://a.example/&quot;&gt;&lt;b&gt;">x</span></p>'],
  ])('%s', (_, markdown, expected) => expect(previewHTML(markdown).trim()).toBe(expected))
  it('serves images from the app by encoded name', () =>
    expect(memoImageSource('a.png')).toBe('dscontrol://memo/%E5%9B%BE%E7%89%87/a.png'))
})

