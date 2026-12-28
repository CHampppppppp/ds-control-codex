// 网页自己的字用到、而宣传片字体里没有的字，补成几份小字体（思源黑体 Noto Sans SC，OFL）。改了字就重跑：node site/fonts.mjs
import { mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
import { execFileSync } from 'node:child_process'
const here = dirname(fileURLToPath(import.meta.url)), read = f => readFileSync(join(here, f), 'utf8')
const chars = [...new Set(['words.js', 'guide.json', '../docs/agent-prompts.json', 'show/score.js'].map(f => read(f).replace(/^\s*\/\/.*$/gm, '')).join(''))].filter(c => c > '\u2000').sort()
const get = (...a) => execFileSync('curl', ['-sSL', '-A', 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130 Safari/537.36', ...a], { maxBuffer: 1 << 26 })
rmSync(join(here, 'fonts'), { recursive: true, force: true }); mkdirSync(join(here, 'fonts')); let css = '/* node site/fonts.mjs 生成，不要手改 */\n'
const EACH = 300 // 一次要太多字，Google Fonts 不给
for (const weight of [500, 900]) for (let i = 0; i * EACH < chars.length; i++) {
  const some = chars.slice(i * EACH, (i + 1) * EACH), sheet = get(`https://fonts.googleapis.com/css2?family=Noto+Sans+SC:wght@${weight}&text=${encodeURIComponent(some.join(''))}`).toString(), url = sheet.match(/url\((.*?)\)/)?.[1]
  if (!url) throw new Error(sheet.slice(0, 200))
  const name = `site-${weight}-${i + 1}.woff2`, data = get(url); writeFileSync(join(here, 'fonts', name), data); console.log(name, data.length)
  css += `@font-face { font-family: Site; font-weight: ${weight}; font-display: swap; src: url(fonts/${name}) format('woff2'); unicode-range: ${some.map(c => 'U+' + c.codePointAt(0).toString(16)).join(', ')}; }\n`
}
writeFileSync(join(here, 'fonts.css'), css); console.log(chars.length, '个字')
