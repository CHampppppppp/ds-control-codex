// 字体：只取片里用到的字（Google Fonts 的 text= 子集），存成 fonts/*.woff2。改了文案就重跑一次：node fonts.mjs
// 思源黑体（Noto Sans SC，OFL）、Barlow 和 Barlow Condensed（OFL）、JetBrains Mono（OFL）。
import { readFileSync, readdirSync, writeFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { execFileSync } from 'node:child_process'
const here = dirname(fileURLToPath(import.meta.url))
// 所有会出现字的文件都读一遍
const chars = [...new Set(readdirSync(here).filter(f => /\.(js|html)$/.test(f) && !/-data|-parts/.test(f)).map(f => readFileSync(join(here, f), 'utf8').replace(/^\s*(\/\/|\/\*\*).*$/gm, '').replace(/ \/\/ .*$/gm, '')).join(''))] // 注释里的字不算：一次要太多字，Google Fonts 不给
const cjk = chars.filter(c => c > '\u2000').join(''), ascii = Array.from({ length: 95 }, (_, i) => String.fromCharCode(32 + i)).join(''), latin = ascii + '’·'
const get = (...a) => execFileSync('curl', ['-sSL', '-A', 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130 Safari/537.36', ...a], { maxBuffer: 1 << 26 })
mkdirSync(join(here, 'fonts'), { recursive: true })
for (const [name, family, text] of [['lat-900', 'Barlow:wght@900', latin], ['lat-500', 'Barlow:wght@500', latin], ['hei-900', 'Noto+Sans+SC:wght@900', cjk + ascii], ['hei-500', 'Noto+Sans+SC:wght@500', cjk + ascii], ['din-700', 'Barlow+Condensed:wght@700', ascii], ['mono-700', 'JetBrains+Mono:wght@700', ascii]]) {
  const css = get(`https://fonts.googleapis.com/css2?family=${family}&text=${encodeURIComponent(text)}`).toString(), url = css.match(/url\((.*?)\)/)?.[1]
  if (!url) throw new Error(name + ': ' + css.slice(0, 200))
  const data = get(url); writeFileSync(join(here, 'fonts', name + '.woff2'), data); console.log(name, data.length)
}
