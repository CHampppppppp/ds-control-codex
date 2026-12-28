import { existsSync, readFileSync, readdirSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

// TASTE-703: every dictionary in locales/ is measured, each against its own limits. The units are the same (a Chinese
// character is 1, anything else ½: about how wide it is on screen), so a limit is room in the interface; English needs
// more units than Chinese for the same thing, so its limits are larger. Chinese warnings are printed; another
// language's only with `--lang <language>` (it is counted otherwise).
export const limitsBy = {
  'zh-Hans': { action: 6, label: 10, title: 10, hint: 16, status: 16, error: 24, question: 24, other: 24 },
  en: { action: 10, label: 16, title: 16, hint: 26, status: 26, error: 40, question: 40, other: 40 },
}
const tabName = /^(?:app\.tab|settings\.tab|keys\.section|wheel\.page)\.[^.]+\.name$/
// TASTE-702: `cli.*` is what `dsctl` prints in a terminal, one line per key, read by an Agent and by the person beside it.
// It names commands and arguments that cannot be shortened, so its limit is one 80-column line (40 units) instead of a
// page's. Action words (`.action`) keep the page limit.
const cliLimit = 40
// ONBOARD: `guide.*` is the first-run guide: one line at a time on a card of its own, for someone who has never held the
// controller, so it says what to press and for how long in full. Its buttons and state lines keep the page's limits.
const guideLimit = { hans: 80, other: 110 }
// TASTE-702: a key that has to stay longer is listed in locale-length-reasons.json with the longest it may be and why.
// Growing past that length warns again; a reason for a key that is no longer too long warns too, so the list only shrinks.
// TASTE-703: another language's reasons are in locale-length-reasons.<language>.json, the same shape (its own lengths).
const reasonsOf = language => {
  const file = new URL(language === 'zh-Hans' ? './locale-length-reasons.json' : `./locale-length-reasons.${language}.json`, import.meta.url)
  return existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')) : {}
}
const shown = process.argv.includes('--lang') ? process.argv[process.argv.indexOf('--lang') + 1] : 'zh-Hans'

// Measure literal copy in Chinese-character units. Runtime substitutions vary.
// A key icon (`{key:confirm}`, `{pad:cross}`, TASTE-206) is drawn about one character wide.
export function width(text) {
  return Math.ceil([...text.replace(/\{(?:key|pad):\w+\}/g, '\u952e').replace(/\{\w+\}/g, '')].reduce(
    (sum, char) => sum + (/[\u2e80-\uffef]/.test(char) ? 1 : 0.5), 0,
  ))
}

// XP-118: a system's own words (`key@mac`, `key@win`) are measured like every other entry, against their key's limit.
export function limitOf(key, limits) {
  const base = key.split('#')[0].split('@')[0]
  const kind = tabName.test(base) ? 'action' : base.split('.').at(-1)
  const limit = limits[kind] ?? limits.other
  if (/^guide\..*\.(?:title|text)$/.test(base)) return limits === limitsBy['zh-Hans'] ? guideLimit.hans : guideLimit.other
  return base.startsWith('cli.') && kind !== 'action' ? Math.max(limit, cliLimit) : limit
}

// Run as a script (`node scripts/check-locale-length.mjs`); a test imports the measures above without running it.
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main()

function main() {
  const languages = readdirSync(new URL('../locales/', import.meta.url)).filter(name => name.endsWith('.json')).map(name => name.slice(0, -5))
    .sort((a, b) => (a === 'zh-Hans' ? -1 : b === 'zh-Hans' ? 1 : a.localeCompare(b)))
  for (const language of languages) {
    const table = JSON.parse(readFileSync(new URL(`../locales/${language}.json`, import.meta.url), 'utf8'))
    const limits = limitsBy[language] ?? limitsBy.en
    const own = reasonsOf(language)
    const long = Object.entries(table)
      .map(([key, copy]) => ({ key, copy, length: width(copy), limit: limitOf(key, limits) }))
      .filter(({ length, limit }) => length > limit)
    const excused = long.filter(({ key, length }) => own[key] && length <= own[key].max)
    const warnings = long.filter(entry => !excused.includes(entry))
      .sort((a, b) => (b.length - b.limit) - (a.length - a.limit) || a.key.localeCompare(b.key))
    const stale = Object.keys(own).filter(key => !long.some(entry => entry.key === key))
    if (language === shown) {
      for (const { key, copy, length, limit } of warnings) {
        const allowed = own[key] ? `，理由只许到 ${own[key].max}` : ''
        console.warn(`Warning  ${key}  ${length}/${limit} 字（+${length - limit}${allowed}）\n         ${JSON.stringify(copy)}`)
      }
      const file = language === 'zh-Hans' ? 'locale-length-reasons.json' : `locale-length-reasons.${language}.json`
      for (const key of stale) console.warn(`Warning  ${key}  已不超长或已删除：从 scripts/${file} 拿掉`)
    }
    const why = excused.length ? `；${excused.length} 条超长写了理由（scripts/${language === 'zh-Hans' ? 'locale-length-reasons.json' : `locale-length-reasons.${language}.json`}）` : ''
    console.log(`locales/${language}.json  共检查 ${Object.keys(table).length} 条，${warnings.length + stale.length} 条长度提醒${why}。`)
  }

  // TASTE-701: where each sentence of the pages lives (design.md §3.7). `ui/src/rules/hints.json` gives every `.hint` of
  // the pages a page and a place; 常驻 is shown whenever its page, drawer or picker is up. rules/hints.test keeps the
  // table equal to the dictionary and the 常驻 total within budget.
  const places = JSON.parse(readFileSync(new URL('../ui/src/rules/hints.json', import.meta.url), 'utf8'))
  const onPage = place => place === '常驻'
  const resident = Object.entries(places).map(([page, keys]) => [page, Object.values(keys).filter(onPage).length])
  const residentTotal = resident.reduce((sum, [, count]) => sum + count, 0)
  console.log(`每页常驻说明：${resident.filter(([, count]) => count).map(([page, count]) => `${page} ${count}`).join(' · ')}；共 ${residentTotal} 条（上限 50）。`)
}
