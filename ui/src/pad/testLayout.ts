// 测试用：jsdom 没有布局，给元素一个固定的位置。只替换浏览器布局这一外部边界。
export function place(element: Element, left: number, top: number, width = 100, height = 30) {
  const rect = { left, top, width, height, right: left + width, bottom: top + height, x: left, y: top, toJSON: () => ({}) }
  Object.defineProperty(element, 'getBoundingClientRect', { configurable: true, value: () => rect })
}

/** 把容器里每个能停焦点的东西从上往下排成一列（每个 40px 高），容器本身也给一个框。 */
export function layoutColumn(root: ParentNode, selector = 'button, input, select, textarea, [role="tab"], [role="switch"], [role="option"], [tabindex], [data-pad-group], summary, a[href]') {
  let top = 0
  const items = [...root.querySelectorAll(selector)]
  for (const element of items) { place(element, 20, top, 200, 30); top += 40 }
  const frames = '[data-pad-page], dialog, [role="dialog"], [role="tablist"], [data-pad-menu], [role="menu"]'
  for (const element of [...(root instanceof Element && root.matches(frames) ? [root] : []), ...root.querySelectorAll(frames)]) place(element, 0, 0, 1000, Math.max(top, 40))
  return items
}

/** 收起的行里只有样式藏起来的部分（binding-cards.css、styles.css 的 display: none），这里给它们一个空框。 */
const collapsed = '.scene-card[data-expanded="false"] .scene-card-detail'

/** 顶上的页签横排（每个 80px 宽），页面内容竖排在下面；收起的行里藏起来的部分不占位置。 */
export function layoutApp(root: ParentNode) {
  const tabs = [...root.querySelectorAll('[data-pad-tabs] [role="tab"]')]
  tabs.forEach((tab, index) => place(tab, 20 + index * 80, 60, 70, 30))
  const page = root.querySelector('[data-pad-page]')
  if (page) {
    let top = 120
    const hidden = page.querySelector(collapsed) !== null, grouped = page.querySelector('[data-pad-group]') !== null   // most pages have neither: no closest() for each control
    for (const element of page.querySelectorAll('button, input, select, textarea, [role="tab"], [role="switch"], [role="option"], [tabindex], [data-pad-group], summary, a[href]')) {
      if (hidden && element.closest(collapsed)) { place(element, 0, 0, 0, 0); continue }
      if (grouped && element.closest('[data-pad-group]') && !element.hasAttribute('data-pad-group')) { place(element, 30, top, 100, 30); top += 40; continue }
      place(element, 20, top, 300, 30); top += 40
    }
    place(page, 0, 110, 1000, top)
  }
  for (const element of root.querySelectorAll('[data-pad-tabs]')) place(element, 0, 50, 1000, 50)
  ;[...root.querySelectorAll('.top-bar button')].forEach((element, index) => place(element, 400 + index * 70, 10, 60, 30))
}
