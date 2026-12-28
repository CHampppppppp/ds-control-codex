// SHAPE-01 · 谁可以是什么形（design.md §3.17 的六问）。形状扫描（rules/checks/shape.ts）按这里认身份：
// 圆角 6 / 10、胶囊和圆、斜，只许登记过的积木用；行和列是文字列直（S7）量的东西。一处登记，写明为什么。
// 页面不在这里加东西：形是积木的事，要加就是积木多了一种身份。
import type { Role } from './checks/shapeRules'

export const shapeRoles: Record<Role, { selectors: string[]; why: string }> = {
  token: { why: '第三问：内容自己的记号（标签、角标、数目、提过的议题、方案里 App 的字标），6px 圆角。SHAPE-08：主题画布上的小签（斜度、质感）',
    selectors: ['.b-chip', '.b-tag', '.b-chip-badge', '.b-spot-tex', '.b-spot-grip', '.profile-app-mark'] },
  write: { why: '第四问：能在里面写字的地方，单行 6、多行 10',
    selectors: ['input:not([type="checkbox"], [type="radio"], [type="range"], [type="color"])', 'textarea', '.ui-input', '[contenteditable="true"]'] },
  round: { why: '第二问：本来就圆的东西（开关、色块、圆点、圆钮、图标格、装备栏轮上的格）。SHAPE-08：现在的颜色前的圆点（外观、空中作画的笔）',
    selectors: ['[role="switch"]', '.ui-switch', '.ui-switch-thumb', '.b-swatch-dot', '.b-swatches > button:not(.b-swatch-none)', '.b-color-chip', '.b-wheel-slot', '.wheel-slot', '.b-round', '[data-pad-round]', '.b-icon[data-round]', '.scene-current-colour > i'] },
  slab: { why: '第五问：板和板切出来的区域（主题画布上板的斜边那一条把手，形就是板的边）',
    selectors: ['svg[data-slab]', '.b-spot-edge', '.b-sectionbar', '.b-sections-end', '.b-drawer-panel', '.b-scene-stage', '.b-scene-side', '.b-canvas-bar', '.b-canvas-area'] },
  tab: { why: '第五问：选中的页签', selectors: ['.b-tab-plate', '[role="tab"][aria-selected="true"]'] },
  primary: { why: '第五问：主动作（一屏最多一个）', selectors: ['.ui-button--default'] },
  reach: { why: '第五问：清单里选中或有焦点的一行碰到板边的那一头：替它画的那一条（SHAPE-02，edgeRoom.tsx）', selectors: ['.b-reach > i'] },
  row: { why: 'S7：一列里的行（选项行、表单行），左右两边各是一条竖线', selectors: ['.b-opt', '.b-row'] },
  listRow: { why: 'S8：清单里的行（在底上、挨着板边的一列），选中或有焦点时浮在板上', selectors: ['.b-list-detail-list .b-opt', '.b-settings-list .b-opt'] },
  combobox: { why: 'S10：下拉和开清单、开选择器的触发（SHAPE-06：都是 Select 的头，`.ui-select`）', selectors: ['[role="combobox"]', 'select', 'button[aria-haspopup="listbox"]', 'button[aria-haspopup="menu"]', '.ui-select'] },
}

/** S7 的「一列」：行按最近的这一层分组（卡片自己是一列：并排的卡片不比）。 */
export const shapeColumns = ['.b-card', '.b-settings-list', '.b-list-detail-list', '.b-list-detail-detail', '.b-settings-groups', '.b-scene-side', '.b-figure-side-rows', '.b-layer-body', '.b-sample-column', '.b-drawer-panel']
