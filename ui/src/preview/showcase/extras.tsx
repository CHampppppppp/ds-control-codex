// TASTE-201: the showcase parts that are not a grid of states (the slab, the slices). Each block task adds its own here.
import type { ReactNode } from 'react'
import { SlabDemo } from './slabDemo'
import { SliceDemo } from './sliceDemo'
import { LevelDemo } from './levelDemo'
import { FooterDemo } from './footerDemo'
import { MomentDemo } from './momentDemo'
import { ContextDemo } from './contextDemo'
import { LabelsDemo } from './labelsDemo'
import { DrawerDemo } from './drawerDemo'
import { OverviewDemo } from './overviewDemo'
import { HelpDemo } from './helpDemo'
import { StageDemo } from './stageDemo'
import { FilterDemo } from './filterDemo'
import { PopoverDemo } from './popoverDemo'
import { SheetDemo } from './sheetDemo'
import { ControlsDemo } from './controlsDemo'
import { ActionsDemo } from './actionsDemo'
import { ScopeDemo } from './scopeDemo'
import { SampleDemo } from './sampleDemo'
import { PrototypesDemo } from './prototypesDemo'

export interface Extra {
  title: string
  /** The exports of `ui/src/blocks` this shows. */
  blocks: string[]
  render: () => ReactNode
}

export const showcaseExtras: Extra[] = [
  // ST-01: first while the STAGE page prototypes are being looked at.
  { title: '页面原型（STAGE）', blocks: ['OverviewFigure', 'ListDetail', 'SlabPanel', 'SceneLayout', 'ActionRow'], render: () => <PrototypesDemo /> },
  // R3-07: first while the sample is being looked at.
  { title: '样张', blocks: ['ThemeSample'], render: () => <SampleDemo /> },
  // FILTER: first while the filter work is being looked at.
  { title: '滤镜台', blocks: [], render: () => <FilterDemo /> },
  // R3-02: first while the theme scope is being looked at.
  { title: '主题作用域', blocks: ['Slab', 'SlabProvider'], render: () => <ScopeDemo /> },
  { title: '斜板', blocks: ['Slab', 'SlabProvider'], render: () => <SlabDemo /> },
  { title: '切片和焦点', blocks: ['Slice'], render: () => <SliceDemo /> },
  { title: '键位标签和指向线', blocks: ['KeyLabels'], render: () => <LabelsDemo /> },
  { title: '编辑抽屉', blocks: ['Drawer'], render: () => <DrawerDemo /> },
  { title: '总览图', blocks: ['OverviewFigure'], render: () => <OverviewDemo /> },
  { title: '帮助层', blocks: ['HelpLayer', 'HelpButton', 'HelpArea'], render: () => <HelpDemo /> },
  // TASTE-806: not a block yet (blocks/ belongs to the blocks line); it lives in components/level.
  { title: '电平和时间线', blocks: [], render: () => <LevelDemo /> },
  { title: '底栏和草稿条', blocks: ['Footer'], render: () => <FooterDemo /> },
  { title: '时刻', blocks: ['Moment'], render: () => <MomentDemo /> },
  { title: '情境面板', blocks: ['ContextPanel'], render: () => <ContextDemo /> },
  { title: '板上的区域、舞台和全屏', blocks: ['SlabPanel', 'FullScreen'], render: () => <StageDemo /> },
  { title: '情境面板', blocks: ['ContextPanel', 'OptionGroup', 'LayerRow', 'RareRows'], render: () => <ContextDemo /> },
  { title: '浮层', blocks: ['Popover'], render: () => <PopoverDemo /> },
  { title: '片', blocks: ['Sheet'], render: () => <SheetDemo /> },
  { title: '控件的颜色', blocks: ['Switch', 'Slider'], render: () => <ControlsDemo /> },
  { title: '动作排', blocks: ['ActionRow'], render: () => <ActionsDemo /> },
]
