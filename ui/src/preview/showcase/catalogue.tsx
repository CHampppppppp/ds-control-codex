// TASTE-201: every building block in every state, for review. Preview only (not built into the app).
// Each entry names the export it shows; `showcase.test.tsx` fails when a block of `ui/src/blocks` is missing here.
// Later block tasks (202…214) add their own entries. An entry without `legacy` is drawn on 底 (paper).
import { useEffect, useRef, useState, type ReactNode } from 'react'
import * as B from '../../blocks'
import type { PhysicalConfirmState } from '../../contracts/physical-confirm'

export type StateName = '平常' | '焦点' | '按下' | '选中' | '禁用' | '出错' | '空' | '超长'
export interface Entry {
  /** The export of `ui/src/blocks` this shows (several for a family: `DeleteButton`, `RenameButton`…). */
  blocks: string[]
  title: string
  /** Not yet redrawn for TASTE: shown on the old dark surface it was made for. */
  legacy?: boolean
  states: { state: StateName; render: () => ReactNode }[]
}

const long = '这一段文字故意写得很长很长，用来看积木在超长文字下会不会撑破、截断或者重叠'
const noop = () => undefined

/** A control that keeps its own value, so the showcase can be clicked through. */
/** Opens the colour picker inside on show (its 「按下」 state: picked up), the way a click does. */
function Opened({ children }: { children: ReactNode }) {
  const box = useRef<HTMLSpanElement>(null)
  useEffect(() => { box.current?.querySelector<HTMLButtonElement>('.b-color')?.click() }, [])
  return <span ref={box}>{children}</span>
}
function Kept<T>({ initial, children }: { initial: T; children: (value: T, set: (next: T) => void) => ReactNode }) {
  const [value, set] = useState(initial)
  return <>{children(value, set)}</>
}

const confirmState: PhysicalConfirmState = {
  active: true, prompt: 'confirm.title', targets: { left: 315, right: 45 },
  sticks: { left: { x: -0.5, y: 0.6 }, right: { x: 0.2, y: 0.1 } }, triggers: { l2: 0.6, r2: 0.2 },
  inRange: { left: true, right: false, l2: true, r2: false }, progress: 0.4, remaining: 7, timeout: 10,
  gesture: { magnitude: 0.8, tolerance: 20, band: [0.4, 0.8] },
}

const options = [{ value: 'a', label: '慢' }, { value: 'b', label: '中' }, { value: 'c', label: '快' }] as const
const tabs = [{ id: 'one', name: '手柄' }, { id: 'two', name: '组合键' }, { id: 'three', name: '方案' }] as const
const pageTabs = ['键位', '装备栏', '随手记', '提醒', '工坊', '实验室', '设置'].map(name => ({ id: name, name }))

export const catalogue: Entry[] = [
  { blocks: ['TextField'], title: '单行文本', states: [
    { state: '平常', render: () => <Kept initial="喝水">{(v, s) => <B.TextField label="名字" value={v} onCommit={s} />}</Kept> },
    { state: '焦点', render: () => <B.TextField label="名字" value="喝水" onCommit={noop} /> },
    { state: '禁用', render: () => <B.TextField label="名字" value="喝水" onCommit={noop} disabled /> },
    { state: '空', render: () => <B.TextField label="名字" value="" placeholder="起个名字" onCommit={noop} /> },
    { state: '超长', render: () => <B.TextField label="名字" value={long} onCommit={noop} /> },
  ] },
  { blocks: ['TextArea'], title: '多行文本', states: [
    { state: '平常', render: () => <Kept initial={'第一行\n第二行'}>{(v, s) => <B.TextArea label="正文" value={v} rows={3} onCommit={s} />}</Kept> },
    { state: '禁用', render: () => <B.TextArea label="正文" value="第一行" rows={3} onCommit={noop} disabled /> },
    { state: '空', render: () => <B.TextArea label="正文" value="" placeholder="写点什么" rows={3} onCommit={noop} /> },
    { state: '超长', render: () => <B.TextArea label="正文" value={long + long} rows={3} onCommit={noop} /> },
  ] },
  { blocks: ['IntegerField', 'DecimalField'], title: '数字', states: [
    { state: '平常', render: () => <Kept initial={12}>{(v, s) => <B.IntegerField label="次数" value={v} min={0} max={99} unit="次" onCommit={s} />}</Kept> },
    { state: '焦点', render: () => <B.DecimalField label="灵敏度" value={1.25} min={0} max={4} step={0.05} onCommit={noop} /> },
    { state: '禁用', render: () => <B.IntegerField label="次数" value={12} onCommit={noop} disabled /> },
    { state: '空', render: () => <B.IntegerField label="次数" value={undefined} optional onCommit={noop} /> },
    { state: '出错', render: () => <B.IntegerField label="次数（输入 120 再回车）" value={99} min={0} max={99} onCommit={noop} /> },
  ] },
  { blocks: ['ColorField', 'PadColorPicker'], title: '手柄取色器', states: [
    { state: '平常', render: () => <Kept initial="#4b6bfb">{(v, s) => <B.ColorField label="自选颜色" value={v} onCommit={s} />}</Kept> },
    { state: '按下', render: () => <Opened><Kept initial="#e4231b">{(v, s) => <B.ColorField label="自选颜色" value={v} onCommit={s} />}</Kept></Opened> },
    { state: '禁用', render: () => <B.ColorField label="自选颜色" value="#4b6bfb" onCommit={noop} disabled /> },
  ] },
  { blocks: ['SwatchField'], title: '颜色', legacy: true, states: [
    { state: '平常', render: () => <Kept initial="#4b6bfb">{(v, s) => <B.SwatchField label="颜色" value={v} onCommit={s} />}</Kept> },
    { state: '选中', render: () => <Kept<string | null> initial={null}>{(v, s) => <B.SwatchField label="颜色" none="默认" value={v} onCommit={s} />}</Kept> },
    { state: '禁用', render: () => <B.SwatchField label="颜色" value="#4b6bfb" onCommit={noop} disabled /> },
  ] },
  { blocks: ['Segmented'], title: '分段', legacy: true, states: [
    { state: '平常', render: () => <Kept initial="b">{(v, s) => <B.Segmented label="速度" options={options} value={v} onChange={s} />}</Kept> },
    { state: '禁用', render: () => <B.Segmented label="速度" options={options} value="b" onChange={noop} disabled /> },
    { state: '选中', render: () => <B.Segmented label="速度" options={[...options.slice(0, 2), { value: 'c', label: '快', disabled: true }]} value="a" onChange={noop} /> },
  ] },
  { blocks: ['Select'], title: '下拉', states: [
    { state: '平常', render: () => <Kept initial="memo">{(v, s) => <B.Select label="去向" value={v} onValueChange={s}><option value="memo">只存随手记</option><option value="repo">个人笔记</option></B.Select>}</Kept> },
    { state: '禁用', render: () => <B.Select label="去向" disabled value="memo" onValueChange={noop}><option value="memo">只存随手记</option></B.Select> },
    { state: '超长', render: () => <B.Select label="去向" value="long" onValueChange={noop}><option value="long">{long}</option></B.Select> },
  ] },
  { blocks: ['Switch'], title: '开关', legacy: true, states: [
    { state: '平常', render: () => <Kept initial={false}>{(v, s) => <B.Switch label="开" checked={v} onChange={s} />}</Kept> },
    { state: '选中', render: () => <B.Switch label="开" checked onChange={noop} /> },
    { state: '禁用', render: () => <B.Switch label="开" checked={false} onChange={noop} disabled /> },
  ] },
  { blocks: ['ToggleChips'], title: '多选芯片', states: [
    { state: '平常', render: () => <Kept<string[]> initial={['tech']}>{(v, s) => <B.ToggleChips label="标签" options={[{ value: 'work', label: '工作' }, { value: 'tech', label: '技术' }, { value: 'health', label: '健康' }]} values={v} onChange={s} />}</Kept> },
    { state: '禁用', render: () => <B.ToggleChips label="标签" options={[{ value: 'work', label: '工作' }]} values={['work']} onChange={noop} disabled /> },
    { state: '超长', render: () => <B.ToggleChips label="标签" options={[{ value: 'long', label: long }]} values={[]} onChange={noop} /> },
  ] },
  { blocks: ['Slider'], title: '滑条', legacy: true, states: [
    { state: '平常', render: () => <Kept initial={60}>{(v, s) => <B.Slider label="音量" value={v} min={0} max={100} unit="%" onCommit={s} />}</Kept> },
    { state: '禁用', render: () => <B.Slider label="音量" value={60} min={0} max={100} unit="%" onCommit={noop} disabled /> },
    { state: '空', render: () => <B.Slider label="音量" value={0} min={0} max={100} unit="%" onCommit={noop} /> },
  ] },
  // TASTE-214: the small parts are redrawn; drawn on 底 like the option rows.
  { blocks: ['Button', 'AddButton'], title: '按钮', states: [
    { state: '平常', render: () => <B.Inline><B.Button kind="primary">应用</B.Button><B.Button>取消</B.Button><B.Button kind="quiet">恢复默认</B.Button><B.Button kind="danger">放弃</B.Button></B.Inline> },
    { state: '焦点', render: () => <B.Button kind="primary">应用</B.Button> },
    { state: '选中', render: () => <B.Inline><B.AddButton>新建闹钟</B.AddButton><B.Button size="lg" kind="primary">开始试一次</B.Button></B.Inline> },
    { state: '按下', render: () => <B.Button pressed>录音中</B.Button> },
    { state: '禁用', render: () => <B.Inline><B.Button kind="primary" disabled>应用</B.Button><B.AddButton disabled>新建</B.AddButton></B.Inline> },
    { state: '超长', render: () => <B.AddButton>{long}</B.AddButton> },
  ] },
  { blocks: ['IconButton', 'DeleteButton', 'RenameButton', 'MoreButton', 'DeleteIcon'], title: '图标按钮', states: [
    { state: '平常', render: () => <B.Inline><B.RenameButton of="喝水" /><B.DeleteButton of="喝水" /><B.MoreButton of="喝水" /><B.IconButton label="播放" icon="▶" filled /></B.Inline> },
    { state: '焦点', render: () => <B.DeleteButton of="喝水" /> },
    { state: '禁用', render: () => <B.Inline><B.RenameButton of="喝水" disabled /><B.DeleteButton of="喝水" disabled /></B.Inline> },
    { state: '选中', render: () => <span><B.DeleteIcon /> 菜单里的删除</span> },
  ] },
  { blocks: ['TabBar', 'Keycap', 'Sections'], title: '翻页条', states: [
    { state: '平常', render: () => <Kept<string> initial="keys">{(v, s) => <B.TabBar level="page" label="页签" tabs={pageTabs} value={v} onChange={s} />}</Kept> },
    { state: '焦点', render: () => <Kept<string> initial="one">{(v, s) => <B.TabBar level="section" label="小分页" tabs={tabs} value={v} onChange={s} />}</Kept> },
    { state: '选中', render: () => <Kept<string> initial="two">{(v, s) => <B.Sections label="小分页" sections={tabs} value={v} onChange={s} panels={{ one: <B.Hint>第一页</B.Hint>, two: <B.Hint>第二页</B.Hint>, three: <B.Hint>第三页</B.Hint> }} />}</Kept> },
    { state: '禁用', render: () => <B.Keycap glyph="tabPrev" label="上一页" disabled onPress={noop} /> },
  ] },
  { blocks: ['ChipBar'], title: '芯片条', legacy: true, states: [
    { state: '平常', render: () => <Kept initial="main">{(v, s) => <B.ChipBar label="技能轮" items={[{ id: 'main', name: '主轮', badge: 'L2+R2' }, { id: 'work', name: '工作' }]} value={v} onChange={s} onAdd={noop} addLabel="新技能轮" onRename={noop} onDelete={noop} />}</Kept> },
    { state: '禁用', render: () => <B.ChipBar label="技能轮" items={[{ id: 'main', name: '主轮' }]} value="main" onChange={noop} onAdd={noop} addLabel="新技能轮" canAdd={false} onDelete={noop} canDelete={false} /> },
    { state: '超长', render: () => <B.ChipBar label="技能轮" items={[{ id: 'long', name: long }]} value="long" onChange={noop} /> },
  ] },
  // TASTE-204: the option row, the settings pages' main block. Drawn on 底 with 墨, like the mock's sheet.
  { blocks: ['SwitchRow', 'ChoiceRow', 'AmountRow', 'OpenRow'], title: '选项行', states: [
    { state: '平常', render: () => <B.Rows>
      <Kept initial={false}>{(v, s) => <B.SwitchRow title="反转滚动" checked={v} onChange={s} />}</Kept>
      <Kept initial="b">{(v, s) => <B.ChoiceRow title="手感" value={v} options={options} onChange={s} />}</Kept>
      <Kept initial={45 as number | undefined}>{(v, s) => <B.AmountRow title="间隔" value={v} min={5} max={120} step={5} unit=" 分" onCommit={s} />}</Kept>
      <B.OpenRow title="时段" value="工作日 09:00 – 18:00" onOpen={noop} />
      <B.OpenRow title="删除这个闹钟" tone="danger" onOpen={noop} />
    </B.Rows> },
    { state: '焦点', render: () => <B.Rows><Kept initial={0.4 as number | undefined}>{(v, s) => <B.AmountRow title="重复间隔" value={v} min={0} max={2} step={0.05} unit=" 秒" onCommit={s} />}</Kept></B.Rows> },
    { state: '选中', render: () => <B.Rows><B.SwitchRow title="锁定时同时锁屏" checked onChange={noop} /><B.ChoiceRow title="闲置自动锁定" value="c" options={options} onChange={noop} /></B.Rows> },
    { state: '禁用', render: () => <B.Rows><B.SwitchRow title="保险墙" checked={false} disabled onChange={noop} /><B.AmountRow title="音量" value={80} min={0} max={100} unit="%" disabled onCommit={noop} /></B.Rows> },
    { state: '出错', render: () => <B.Rows><B.AmountRow title="光标速度" value={1600} min={100} max={5000} step={50} error="数值非法" onCommit={noop} /></B.Rows> },
    { state: '空', render: () => <B.Rows><B.AmountRow title="底噪" value={undefined} min={-100} max={0} optional onCommit={noop} /><B.OpenRow title="添加闹钟" onOpen={noop} /></B.Rows> },
    { state: '超长', render: () => <B.Rows><B.OpenRow title={long} value={long} onOpen={noop} /><B.ChoiceRow title={long} value="a" options={[{ value: 'a', label: long }]} onChange={noop} /></B.Rows> },
  ] },
  { blocks: ['Rows', 'Row', 'Hint', 'FieldError'], title: '行', legacy: true, states: [
    { state: '平常', render: () => <B.Rows><B.Row title="灵敏度" range="0–4" hint="越大越快"><B.Slider label="灵敏度" value={2} min={0} max={4} onCommit={noop} /></B.Row><B.Row title="自动翻页"><B.Switch label="自动翻页" checked onChange={noop} /></B.Row></B.Rows> },
    { state: '出错', render: () => <B.Rows><B.Row title="次数" error="不能超过 99"><B.IntegerField label="次数" value={120} onCommit={noop} /></B.Row></B.Rows> },
    { state: '超长', render: () => <B.Rows><B.Row title={long} hint={long}><B.Switch label="开" checked={false} onChange={noop} /></B.Row></B.Rows> },
    { state: '选中', render: () => <B.Rows><B.Row title="镜像" mirror mark={<B.Hint tone="warning">只在 Global</B.Hint>}><B.Switch label="镜像" checked onChange={noop} /></B.Row></B.Rows> },
  ] },
  { blocks: ['Card'], title: '卡片', legacy: true, states: [
    { state: '平常', render: () => <B.Card title="喝水" hint="每两小时一次" actions={<B.DeleteButton of="喝水" />} foot={<B.Button>试一下</B.Button>}><B.Hint>下一次 15:30</B.Hint></B.Card> },
    { state: '空', render: () => <B.Card title="还没有提醒" /> },
    { state: '超长', render: () => <B.Card title={long} hint={long}>{long}</B.Card> },
  ] },
  { blocks: ['Notice', 'Inline', 'Steps'], title: '提示和步骤', states: [
    { state: '平常', render: () => <B.Notice>已保存</B.Notice> },
    { state: '出错', render: () => <B.Notice tone="error">没连上手柄</B.Notice> },
    { state: '选中', render: () => <B.Steps title="三步装好" items={['下载', '打开', '允许辅助功能']} /> },
    { state: '超长', render: () => <B.Inline spread><B.Hint>{long}</B.Hint><B.Button>好</B.Button></B.Inline> },
  ] },
  { blocks: ['Tally'], title: '分档计数', states: [
    { state: '平常', render: () => <B.Tally label="点数" columns={[3, 5, 2, 7, 4, 1].map((count, i) => ({ label: String(i + 1), count }))} /> },
    { state: '选中', render: () => <B.Tally label="点数" color="#7f5af0" columns={[2, 9, 4, 6].map((count, i) => ({ label: String(i + 1), count }))} /> },
    { state: '空', render: () => <B.Tally label="点数" columns={['0', '1'].map(label => ({ label, count: 0 }))} /> },
    { state: '超长', render: () => <B.Tally label="点数" columns={Array.from({ length: 20 }, (_, i) => ({ label: String(i + 1), count: (i * 7) % 11 }))} /> },
  ] },
  { blocks: ['ListDetail', 'CardGrid', 'SettingsColumn'], title: '页面布局', legacy: true, states: [
    { state: '平常', render: () => <div className="sc-frame"><B.ListDetail list={<B.Hint>清单</B.Hint>} detail={<B.Hint>详情</B.Hint>} /></div> },
    { state: '选中', render: () => <div className="sc-frame"><B.CardGrid min={120}><B.Card title="一" /><B.Card title="二" /><B.Card title="三" /></B.CardGrid></div> },
    { state: '空', render: () => <div className="sc-frame"><B.SettingsColumn aside={<B.Hint>预览</B.Hint>}><B.Card title="一组设置" /></B.SettingsColumn></div> },
  ] },
  { blocks: ['PhysicalConfirmPad'], title: '实体确认', legacy: true, states: [
    { state: '平常', render: () => <B.PhysicalConfirmPad state={confirmState} onCancel={noop} /> },
    { state: '空', render: () => <B.PhysicalConfirmPad state={null} onCancel={noop} /> },
    { state: '出错', render: () => <B.PhysicalConfirmPad state={{ ...confirmState, active: false, unavailable: 'noController' }} onCancel={noop} /> },
  ] },
]
