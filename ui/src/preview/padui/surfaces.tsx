// 悬浮面板和虚拟键盘样稿（规范第 8 节）。只用 App 现有的组件和颜色变量；不接进 App。
// 键盘模拟手柄：方向键 = 十字键，回车 = ✕，Esc = ○，F = □，T = △，Q / E = L1 / R1，Z = L2，C = R2，O = Options。
import { StrictMode, useEffect, useRef, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { Button } from '../../components/ui/button'
import { Select } from '../../components/ui/select'
import { nearest, panOf, visible } from './padLayer'
import '../../styles.css'
import '../preview.css'
import './live.css'
import './surfaces.css'

type Key = 'up' | 'down' | 'left' | 'right' | 'confirm' | 'back' | 'square' | 'primary' | 'l1' | 'r1' | 'l2' | 'r2' | 'options'
const keyboard: Record<string, Key> = { ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right', Enter: 'confirm', Escape: 'back', f: 'square', t: 'primary', q: 'l1', e: 'r1', z: 'l2', c: 'r2', o: 'options' }
type Cue = 'select' | 'wall' | 'activate' | 'open' | 'close' | 'detent' | 'focus' | 'deny'
const cueName: Record<Cue, string> = { select: '轻敲', wall: '碰壁', activate: '确认', open: '打开', close: '关闭', detent: '咔', focus: '聚焦', deny: '拒绝' }

// 演示用的小词表；真机的候选字来自系统输入法（VKEYBOARD 定）。
const words: Record<string, string[]> = {
  ni: ['你', '尼', '泥'], hao: ['好', '号', '浩'], nihao: ['你好'], shou: ['手', '首', '收'], bing: ['柄', '兵', '并'], shoubing: ['手柄'],
  ce: ['测', '侧', '册'], shi: ['是', '试', '事', '时'], ceshi: ['测试'], sui: ['随', '岁'], ji: ['记', '机', '及'], suishouji: ['随手记'],
  zhong: ['中', '种'], wen: ['文', '问'], zhongwen: ['中文'], ming: ['明'], tian: ['天', '填'], mingtian: ['明天'], yan: ['验', '眼'],
}
const candidatesOf = (pinyin: string) => pinyin ? (words[pinyin] ?? Object.entries(words).filter(([key]) => key.startsWith(pinyin)).flatMap(([, list]) => list).slice(0, 8)) : []

const rows = ['1234567890', 'qwertyuiop', 'asdfghjkl', 'zxcvbnm']
const tagList = ['工作', '健康', '技术', '待办']
const repos = ['只存随手记', 'ds-control', '个人笔记']
type Field = 'title' | 'body'

function Surfaces() {
  const [text, setText] = useState<Record<Field, string>>({ title: '', body: '' })
  const [caret, setCaret] = useState<Record<Field, number>>({ title: 0, body: 0 })
  const [tags, setTags] = useState<string[]>(['技术'])
  const [repo, setRepo] = useState(repos[0])
  const [kb, setKb] = useState<{ field: Field; chinese: boolean; caps: boolean; pinyin: string } | null>(null)
  const [note, setNote] = useState('')
  const [ring, setRing] = useState<DOMRect | null>(null)
  const [cues, setCues] = useState<{ id: number; cue: Cue; pan: number }[]>([])
  const counter = useRef(0)
  const state = useRef({ text, caret, kb, tags }); state.current = { text, caret, kb, tags }

  const cue = (name: Cue, pan = 0) => {
    const id = ++counter.current
    setCues(list => [...list.slice(-3), { id, cue: name, pan }])
    setTimeout(() => setCues(list => list.filter(item => item.id !== id)), 2000)
  }
  const say = useRef(cue); say.current = cue

  useEffect(() => {
    let frame = 0
    const follow = () => { const element = document.activeElement; setRing(element && element !== document.body ? element.getBoundingClientRect() : null); frame = requestAnimationFrame(follow) }
    follow(); requestAnimationFrame(() => document.querySelector<HTMLElement>('[data-field="title"]')?.focus())
    return () => cancelAnimationFrame(frame)
  }, [])

  useEffect(() => {
    const insert = (field: Field, value: string) => {
      const { text: all, caret: at } = state.current
      setText({ ...all, [field]: all[field].slice(0, at[field]) + value + all[field].slice(at[field]) })
      setCaret({ ...at, [field]: at[field] + value.length })
    }
    const erase = (field: Field) => {
      const { text: all, caret: at } = state.current
      if (at[field] === 0) return false
      setText({ ...all, [field]: all[field].slice(0, at[field] - 1) + all[field].slice(at[field]) })
      setCaret({ ...at, [field]: at[field] - 1 })
      return true
    }
    const area = () => document.querySelector<HTMLElement>(state.current.kb ? '.vk' : '.memo-panel')!
    const move = (direction: 'up' | 'down' | 'left' | 'right') => {
      const current = document.activeElement as HTMLElement
      const list = [...area().querySelectorAll<HTMLElement>('button, select, [data-field]')].filter(element => element !== current && visible(element)).map(element => ({ element, box: element.getBoundingClientRect() }))
      const next = nearest(current.getBoundingClientRect(), direction, list)
      if (next) { next.focus(); say.current('select', panOf(next)) } else say.current('wall', direction === 'left' ? -0.6 : direction === 'right' ? 0.6 : 0)
    }
    const closeKeyboard = (field: Field) => { setKb(null); requestAnimationFrame(() => document.querySelector<HTMLElement>(`[data-field="${field}"]`)?.focus()) }

    const press = (key: Key) => {
      const current = document.activeElement as HTMLElement
      const board = state.current.kb
      if (key === 'up' || key === 'down' || key === 'left' || key === 'right') return move(key)

      if (board) {   // 虚拟键盘打开时（规范 8.2）
        const field = board.field
        const commit = (value: string) => { insert(field, value); setKb({ ...board, pinyin: '' }) }
        if (key === 'confirm') {
          const value = current.dataset.key, candidate = current.dataset.candidate
          if (candidate) { commit(candidate); say.current('activate', panOf(current)); return }
          if (!value) return
          say.current('activate', panOf(current))
          if (value === 'lang') return setKb({ ...board, chinese: !board.chinese, pinyin: '' })
          if (value === 'voice') return setNote('真机：开始语音输入，说完填进来')
          if (value === 'space') return board.pinyin ? commit(candidatesOf(board.pinyin)[0] ?? board.pinyin) : insert(field, ' ')
          if (value === 'delete') return press('square')
          if (value === 'done') return press('r2')
          if (board.chinese && /[a-z]/.test(value)) return setKb({ ...board, pinyin: board.pinyin + value })
          return insert(field, board.caps ? value.toUpperCase() : value)
        }
        if (key === 'square') {
          if (board.pinyin) { setKb({ ...board, pinyin: board.pinyin.slice(0, -1) }); say.current('detent', -0.3) }
          else if (erase(field)) say.current('detent', -0.3); else say.current('wall', -0.6)
          return
        }
        if (key === 'primary') { say.current('activate'); return board.pinyin ? commit(candidatesOf(board.pinyin)[0] ?? board.pinyin) : insert(field, ' ') }
        if (key === 'l1' || key === 'r1') {
          const at = state.current.caret[field], next = at + (key === 'l1' ? -1 : 1)
          if (next < 0 || next > state.current.text[field].length) return say.current('wall', key === 'l1' ? -0.6 : 0.6)
          setCaret({ ...state.current.caret, [field]: next }); return say.current('select', key === 'l1' ? -0.3 : 0.3)
        }
        if (key === 'l2') { setKb({ ...board, caps: !board.caps }); return say.current('activate') }
        if (key === 'options') { setKb({ ...board, chinese: !board.chinese, pinyin: '' }); return say.current('activate') }
        if (key === 'r2') { if (board.pinyin) insert(field, board.pinyin); say.current('activate'); return closeKeyboard(field) }
        if (key === 'back') { say.current('close'); return closeKeyboard(field) }
        return
      }

      // 面板（规范 8.1）
      const field = current.dataset.field as Field | undefined
      if (key === 'confirm') {
        if (field) { setKb({ field, chinese: true, caps: false, pinyin: '' }); say.current('focus'); requestAnimationFrame(() => document.querySelector<HTMLElement>('.vk [data-key="g"]')?.focus()); return }
        if (current.tagName === 'SELECT') { say.current('open'); (current as HTMLSelectElement).showPicker?.(); return }
        say.current('activate', panOf(current)); current.click(); return
      }
      if (key === 'r2') { if (current.tagName === 'SELECT') { say.current('open'); (current as HTMLSelectElement).showPicker?.() } else say.current('deny'); return }
      if (key === 'primary') { say.current('activate'); setNote('已保存。真机接着走「提 issue」那一步'); return }
      if (key === 'back') { say.current('close'); setNote('取消。真机：有改动时先问一句「放弃这条随手记？」'); return }
      say.current('deny')
    }

    const handler = (event: KeyboardEvent) => {
      if (event.metaKey || event.ctrlKey || event.altKey) return
      const key = keyboard[event.key.length === 1 ? event.key.toLowerCase() : event.key]
      if (!key) return
      event.preventDefault(); event.stopPropagation(); press(key)
    }
    window.addEventListener('keydown', handler, true)
    return () => window.removeEventListener('keydown', handler, true)
  }, [])

  const show = (field: Field) => {
    const value = text[field], at = caret[field]
    if (!kb || kb.field !== field) return value
    return <>{value.slice(0, at)}{kb.pinyin && <u>{kb.pinyin}</u>}<i className="vk-caret" />{value.slice(at)}</>
  }
  const candidates = kb ? candidatesOf(kb.pinyin) : []

  return <>
    <div className="preview-banner"><span>样稿 · 随手记悬浮面板 + 虚拟键盘（规范第 8 节）</span>
      <span>方向键 = 十字键 · 回车 = ✕ · Esc = ○ · F = □ · T = △ · Q / E = L1 / R1 · Z = L2 · C = R2 · O = Options</span></div>
    <div className="surfaces-desk" data-pad-skip>
      <div className="surfaces-app"><b>其他 App（例如 Chrome）</b><span>面板不抢前台：键盘照旧打给这个 App，只有手柄由面板接管。</span></div>
    </div>

    <aside className="memo-panel" aria-label="整理随手记">
      <header><strong>整理随手记</strong><small>11 月 20 日 15:30 · 1 分 15 秒</small></header>
      <label>标题<div className="memo-field" data-field="title" tabIndex={0} role="textbox" aria-label="标题">{show('title') || <span className="memo-placeholder">✕ 打字</span>}</div></label>
      <label>正文<div className="memo-field memo-body" data-field="body" tabIndex={0} role="textbox" aria-label="正文">{show('body') || <span className="memo-placeholder">明天把麦克风锁定的真机验收补上</span>}</div></label>
      <div className="memo-tags" role="group" aria-label="标签">
        {tagList.map(tag => <button key={tag} type="button" className="memo-tag" aria-pressed={tags.includes(tag)} onClick={() => setTags(list => list.includes(tag) ? list.filter(item => item !== tag) : [...list, tag])}>{tag}</button>)}
      </div>
      <label>去向<Select value={repo} onValueChange={next => setRepo(next)} aria-label="去向">{repos.map(item => <option key={item}>{item}</option>)}</Select></label>
      <footer><Button variant="outline" onClick={() => setNote('取消。真机：有改动时先问一句「放弃这条随手记？」')}>取消</Button><Button onClick={() => setNote('已保存。真机接着走「提 issue」那一步')}>保存</Button></footer>
      {note && <p className="memo-note" role="status">{note}</p>}
    </aside>

    {kb && <section className="vk" aria-label="虚拟键盘">
      <div className="vk-line"><span className="vk-target">{kb.field === 'title' ? '标题' : '正文'}</span>
        <span className="vk-candidates">{candidates.length ? candidates.map(word => <button key={word} type="button" data-candidate={word}>{word}</button>) : <small>{kb.chinese ? '打拼音，候选字出在这里（演示词表：nihao、shoubing、ceshi、suishouji、mingtian）' : '英文'}</small>}</span></div>
      {rows.map(row => <div key={row} className="vk-row">{[...row].map(letter => <button key={letter} type="button" data-key={letter}>{kb.caps && !kb.chinese ? letter.toUpperCase() : letter}</button>)}</div>)}
      <div className="vk-row vk-bottom">
        <button type="button" data-key="lang">{kb.chinese ? '中' : '英'}<small>Options</small></button>
        <button type="button" data-key="voice">语音</button>
        <button type="button" data-key="space" className="vk-space">空格<small>△</small></button>
        <button type="button" data-key="delete">删除<small>□</small></button>
        <button type="button" data-key="done" className="vk-done">完成<small>R2</small></button>
      </div>
    </section>}

    {ring && <div className="pad-ring" style={{ top: ring.top - 4, left: ring.left - 4, width: ring.width + 8, height: ring.height + 8 }} />}
    <div className="pad-cues">{cues.map(item => <span key={item.id}><small>音圈</small>{cueName[item.cue]} <small>{item.cue}</small>{item.pan ? <small>{item.pan < 0 ? `偏左 ${-item.pan}` : `偏右 ${item.pan}`}</small> : null}</span>)}</div>
    <footer className="pad-hints" data-active="true">
      <span className="pad-hints-mode">{kb ? '虚拟键盘' : '随手记面板'}</span><span className="pad-hints-spacer" />
      {(kb ? [['✕', '打字'], ['□', '删除'], ['△', '空格'], ['L1 R1', '移光标'], ['R2', '完成'], ['○', '收起']] : [['✕', '选择 / 打字'], ['△', '保存'], ['○', '取消']]).map(([glyph, label]) =>
        <span key={label} className="pad-hint"><span className={`pad-glyph ${glyph.length === 1 ? 'pad-glyph-round' : ''}`}>{glyph}</span>{label}</span>)}
    </footer>
  </>
}

createRoot(document.getElementById('root')!).render(<StrictMode><Surfaces /></StrictMode>)
