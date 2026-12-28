// 背景里的图形：△○□✕ 自己画，其余取自 Lucide（ISC，应用里用的同一套图标）。改了下面的单子就重跑：node glyphs.mjs <装过依赖的 ui 目录>
import { readFileSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'
const here = dirname(fileURLToPath(import.meta.url)), icons = join(process.argv[2] ?? join(here, '../../ui'), 'node_modules/lucide-react/dist/esm/icons')
const USED = `mic audio-lines message-circle terminal corner-down-left keyboard code-xml mouse-pointer-2 move hand pointer square-dashed-mouse-pointer waves anchor shield-check fish sparkles palette sliders-horizontal command
  laptop monitor rabbit arrow-left-right server bell droplet coffee calendar-days utensils eye clock footprints git-pull-request circle-dot lightbulb file-text tag flask-conical dice-5 pencil box sun tree-pine heart-pulse leaf bird
  heart hand-heart activity users gamepad-2 star git-fork zap vibrate volume-2 check copy book-marked trash-2 receipt send moon layers package rocket`.split(/\s+/)
const shape = ([tag, { key, fill, ...a }]) => `<${tag} ${Object.entries(a).map(([k, v]) => `${k}="${v}"`).join(' ')}/>`
const data = Object.fromEntries(USED.map(name => {
  let text = readFileSync(join(icons, name + '.mjs'), 'utf8'); const alias = text.match(/export \{ default \} from '\.\/(.*?)'/)?.[1]; if (alias) text = readFileSync(join(icons, alias), 'utf8') // 改过名的图标，跟着它指的那个走
  const node = text.match(/__iconNode = ([\s\S]*?);\nconst/)?.[1]
  if (!node) throw new Error(name); return [name, new Function('return ' + node)().map(shape).join('')]
}))
Object.assign(data, { triangle: '<path d="M12 3.4 21.6 20H2.4Z"/>', circle: '<circle cx="12" cy="12" r="9.2"/>', square: '<path d="M3.4 3.4h17.2v17.2H3.4Z"/>', cross: '<path d="M4 4 20 20M20 4 4 20"/>' })
writeFileSync(join(here, 'glyph-data.js'), '// 由 glyphs.mjs 生成，不要手改。Lucide（ISC）；△○□✕ 是自己画的\nexport const GLYPHS = ' + JSON.stringify(data, null, 1) + '\n')
console.log(Object.keys(data).length)
