# DS Control ⇄ 浏览器扩展协议（v1）

TSK-VIMIUM 定义；AGENT-WEB 复用同一通道和元素模型。改动这里的消息要同时改 `Sources/ds-pad/WebLink.swift`、`WebControl.swift`、`background_scripts/ds_bridge.js`、`content_scripts/ds_gamepad.js`、`content_scripts/ds_pick_*.js` 及其测试。

## 链路

```
DS Control（WebLink，Unix socket ~/Library/Application Support/DS Control/web-bridge.sock，0600）
   ⇅ 每帧：4 字节小端长度 + UTF-8 JSON 对象（上限 1 MB，与 Chrome native messaging 一致）
ds-control-web-host（Chrome 为扩展启动的 native messaging 宿主，stdio，原样转发整帧）
   ⇅ chrome.runtime.connectNative("com.dscontrol.web_bridge")
background_scripts/ds_bridge.js
   ⇅ chrome.tabs.sendMessage(tab, {handler:"dsGamepad", command, args}, {frameId:0 | childFrameId})
content_scripts/ds_gamepad.js（路由与会话：命令表、选中状态、id；顶层 frame 负责浮层与全局事件）
   ├ ds_pick_read.js     只读：元素收集、文本、定位检查（locate）；不改页面、不滚动、不派发事件
   ├ ds_pick_perform.js  改页面：聚焦、写值、滚动；每个回退都在回复里写明
   └ ds_pick_overlay.js  浮层绘制
content_scripts/ds_page_hook.js（MAIN world：记录页面自己挂的事件监听，供只读收集用）
```

- **读不改页面。** `elements.list`、`frames.list`、`page.read`、`page.status`、`element.locate`、`element.resolve` 不写 DOM、不滚动、不聚焦、不派发页面事件。唯一例外是与 `ds_page_hook.js` 之间的私有同步事件：隔离世界派发 `__ds_control_list_listeners__`，MAIN world 当即回 `__ds_control_listeners__`（`detail` 为 JSON 字符串：按 `querySelectorAll("*")` 下标的路径数组，跨影子根逐级下钻）。没有 `data-ds-listen` 之类的标记属性。可滚动判断只看样式与尺寸（`DomUtils.isScrollableByLayout`），不再 ±1px 试滚。
- **不在页面里合成点击（D1）。** 页面里没有 PointerEvent / MouseEvent 合成；要点击的元素由 `element.locate` 在页内检查一次，App 用 `realClick` 的屏幕点真实点击。Vimium 自带的键盘 `f` 模式（`DomUtils.simulateClick`）不属于手柄选择，保持上游原样。
- **弹层只认标准语义。** 弹层选择器一条，元素列表与 `page.read` 共用：`dialog[open]`、`[role=dialog|alertdialog|menu|listbox|tooltip]`、`[aria-modal="true"]`，浏览器支持时加 `:popover-open`。不写任何组件库专有选择器。

- 宿主清单：DS Control 启动时写到每个已安装的 Chrome 系浏览器（Chrome / Beta / Dev / Canary / Chromium）的 `NativeMessagingHosts/com.dscontrol.web_bridge.json`，`allowed_origins` 只有 `chrome-extension://linmkdmahhciadlmedajkpcmmaappehn/`（由 `manifest.json` 的 `key` 固定）。
- `DS_CONTROL_WEB_SOCKET` 环境变量可改 socket 路径（测试用）。
- 每个浏览器进程一条连接（peer）。DS Control 用宿主报告的父进程 pid 向上找到所属 App，只把请求发给前台那个浏览器的连接。

## 消息

所有消息都是 JSON 对象，带 `type`。不认识的 `type` 一律忽略（新扩展配旧 App、旧扩展配新 App 都不会坏）。

| 方向 | type | 字段 | 说明 |
|---|---|---|---|
| 宿主 → App | `host.hello` | `v`, `browserPid` | 宿主连上 socket 后第一帧 |
| 宿主 → 扩展 | `host.connected` / `host.disconnected` | — | App 来了 / 走了（宿主每秒重连） |
| 扩展 → App | `hello` | `v`, `extension`（版本） | 连上和每次 `host.connected` 后都发；App 收到后才认为可用 |
| App → 扩展 | `request` | `v`, `id`, `command`, `args` | |
| 扩展 → App | `reply` | `id`, `ok`, `result` 或 `error` | 每个 request 一个；App 1.5 秒收不到算超时 |
| 扩展 → App | `event` | `event`, `data` | 只来自显示着标记的那个标签页 |

## 元素模型

```json
{ "id": "3:12", "nodeId": 7, "kind": "link|button|input|select|toggle|other", "label": "≤80 字", "rect": {"left":0,"top":0,"width":0,"height":0}, "href": "仅链接", "context": "仅字段：所在分组名" }
```

`rect` 是顶层视口像素。`id` 是「代:序号」，在本文档存活期间有效（页面离开时代号加一）；元素已不在或页面已换，报 `stale-id`。同一文档里，元素节点还在就一直用同一个 id，不在列表里也一样（被面板挡住、换页、筛选）。框架重绘面板、换了新节点时，新节点**只在稳妥时**继承旧 id：旧节点已离开文档，新节点还没有 id，两者指纹相同（种类、role、可读名、最近的带名容器、同指纹中的序号），且这个「种类 + role + 名 + 容器」在离开的节点里和新节点里**各只有一个**；否则给新 id。id 不会移给另一个控件。`context`（仅 `select` / `input` / `toggle`）是最近的带名容器：`dialog`、带名的 `group` / `region` / 地标、`fieldset` 的 `legend`、`table` 的 `caption`；与 `label` 相同时省略。`nodeId` 是当前文档内同一 DOM 节点的 `WeakMap` 引用标识（仅在同一文档存活期间不变，用于跨代校验同一未替换节点及精确计算 Delta）。可见同标签子 frame（`<iframe>` / OOPIF）由 `ds_bridge.js` 自动通过 `webNavigation.getAllFrames` + `frames.list` 换算到顶层视口坐标、统一分配 `<generation>:<seq>` 并将操作路由到对应 `frameId`。

## 命令

结果里常带 `summary`：`count`、`selected`（元素或 null）、`viewport {width, height, window {left, width}, screen {left, width}}`：`width`/`height` 是页面可视区（CSS 像素），`window` 是浏览器窗口在屏幕上的左边和宽度，`screen` 是窗口所在屏幕的可用区域（都是屏幕点）。DS Control 用它们把音圈提示按元素在整块屏幕上的位置分到左右；旧扩展没有 `window`/`screen` 时按页面内位置。

| command | args | result | 说明 |
|---|---|---|---|
| `hints.open` | `color?`（`#rrggbb`，选中框和点的颜色；不给用默认蓝），`arrow?`（拖拽的箭头：`{from, to}` 两个元素 id，或 `{from, dx, dy}` 按 CSS px 位移） | summary | 显示标记，选中聚焦元素或视口左上三分之一附近的元素；`count` 为 0 时不显示 |
| `hints.move` | `direction`: up/down/left/right | summary + `moved` | `moved:false` 是撞墙 |
| `hints.select` | `id` | summary + `moved` | AGENT-WEB 用 |
| `hints.activate` | `newTab?`, `id?`, `keepOverlay?`, `focusOnly?` | summary + `activated`, `focused`, `realClick?`, `viewportPoint?`, `openInNewTab?` | 输入框 / 可编辑区：页内聚焦，`focused:true`，无 `realClick`。其他元素：页内**不点击**，先做 `element.locate` 同样的检查，通过则回 `realClick {x,y}`（屏幕点）和 `viewportPoint {x,y}`（顶层视口 CSS 像素），**由 App 真实点击该点**；检查不通过回 `element.locate` 的拒绝。`newTab`：仅链接，后台在右侧开后台标签，标记保留 |
| `element.locate` | `id?`（不给用当前选中） | `{id, rect, realClick {x,y}, viewportPoint {x,y}}` | 只读的可点检查（D1）：可见、未禁用、不在 `inert` 内、在视口内、中心点深层 `elementFromPoint` 命中本元素（或其后代 / 其 label）。不通过回 `{ok:false, error, by?}`，`error` 见下方错误码，`by` 是挡住或禁用它的元素的简述（`tag#id.class [role=x] "文字"`）。子帧元素由后台换算到顶层：点在子帧可见区外回 `offscreen` 与 `frameClipped:true`（不带 `by`，没有句子） |
| `element.resolve` | `id` | `{item}` | 只读。上一次列表没列出的 id（更早的列表、别的页、被挡住）：元素仍在本文档、已连接且未隐藏时回它现在的元素模型；否则 `stale-id`。只查一次，不重试。子帧 id 按 id 发到该帧，`item.rect` 换算到顶层 |
| `element.input` | `id?`, `mode`: `"fill"\|"insert"`, `text`, `keepOverlay?` | `{activated, selected, focused, enteredLength, fillStatus, valuePreview, matchedOption?, fallback?, fallbackCode?, fallbackReason?, elementGone?, viewport}` | 只写一次，写后实值回读（`fillStatus`: `"exact"\|"transformed"`），页面处理过一轮后再读一次。**页内不重试、不退路**（F12）：写入没生效（值没变、受控输入框把旧值放回、contenteditable 的 `execCommand` 不可用或被拒）回 `{ok:false, error:"VALUE_NOT_SET", code:"VALUE_NOT_SET", readBack, why?}`，`readBack` 是框里现在的值（密码框脱敏），`why` 为码：`no-exec-command`、`no-selection-api`、`exec-command-refused`、`exec-command-threw`、`reverted`（受控输入框放回旧值）；App 接着用粘贴并恢复剪贴板（D1）。唯一保留的退路：原型上没有 value setter 时直接写属性，回 `fallback:true`、`fallbackCode:"no-native-setter"`。`<select>`：只取值或文字完全相同的选项，或去首尾空白、合并空格、忽略大小写后**唯一**相同的那项（后者回 `fillStatus:"transformed"` 与 `matchedOption`）；否则拒绝 `{ok:false, error:"option-not-found:<a, b, …>", code:"NO_SUCH_OPTION", options, optionCount}`，**从不取最接近的**（F9），`options` 最多 12 项、每项最多 40 字，多出时末项为 `…`。写完后元素离开了页面时 `elementGone:true` |
| `hints.close` | — | `{closed:true}` | |
| `page.scroll` | `dx`, `dy`（像素），`in?`（滚动区域 id 或任一元素 id） | `{dx, dy, scrolled, in?, fallback?, fallbackCode?, fallbackValues?, fallbackReason?}`（+ 打开时 summary、`snapped`） | 不给 `in`：滚选中元素最近的可滚动祖先，否则整页；`scrolled`: `"element"\|"window"`。那个盒子没动而改滚整页时 `fallback:true`、`fallbackCode:"scroll-box-stuck"`、`fallbackValues:{box:<标签名>}`；`behavior:"instant"`。给 `in`：只滚这个 id 本身或它最近的可滚动祖先（`dsctl pick scroll --in`），没动就回 `dy:0`（到边），**不改滚别的**；浮层不重列，只跟着更新位置。id 不在本文档回 `stale-id`，它和祖先都不能滚回 `not-scrollable`。子帧元素的 id 由后台转到该帧 |
| `elements.list` | `refresh?` | `{items, scrollAreas, generation, tabId, viewport, frame, scroll, notices, domMutating, open, listenerHook?, skippedFrames?, guessedFrames?}` | 不显示标记也能列出（含可见子 `<iframe>` 元素、滚动余量 `scroll`、滚动区域 `scrollAreas`（见下）与可见提示条 `notices`），AGENT-WEB 用。`listenerHook`：MAIN world 钩子没应答时的原因（此时只靠原生语义收集）。`skippedFrames` / `guessedFrames` 见下方「子帧」 |
| `frames.list` | — | `{frames, viewport}` | 列出当前 frame 视口内可见 `<iframe>`/`<frame>` 内容区矩形，供 `ds_bridge.js` 做子帧坐标换算 |
| `page.read` | — | `{url, title, tabId, lines, totalLines, panelLines, scroll, scrollAreas, viewport, frame, skippedFrames?, guessedFrames?, canvasAreas?}` | 读取页面及可见子帧文本、告警条（`kind:"alert"`）与展开的浮层/检查清单（密码框脱敏），AGENT-WEB 用。来自某个滚动区域隐藏部分的行带 `area`（区域 id）与 `areaDirection`（`down\|up\|left\|right`，要往哪滚才看得见） |
| `page.status` | — | `{url, title, tabId, open, viewport, frame, scroll}` | |
| `tab.select` | `offset`: -1/+1，`color?`（同 `hints.open`） | hints.open 的结果 + `moved`, `tabMoved` | 后台处理：收起旧标签的标记，切过去并在新标签打开标记；到头时 `{count:0, moved:false}` |
| `history.go` | `delta`: -1/+1 | `{}` | 后台处理：收起标记后后退/前进 |

可选参数：`expectedTabId`（页级命令带上后，若当前活动标签页 `tab.id` 不匹配，后台直接返回 `tab-changed`，不转发到新标签页）。

错误码：`no-tab`、`tab-changed`、`unavailable`、`not-scrollable`（`page.scroll {in}`）、`restricted-url`（chrome:// 页面、商店页）、`no-content-script`（内容脚本还没加载；附 `detail`）、`not-open`、`stale-id`、`nothing-selected`、`not-a-link`、`not-editable`、`no-focused-input`、`option-not-found`（CLI 码 `NO_SUCH_OPTION`）、`VALUE_NOT_SET`、`unknown-command`。

退路与拒绝只回**码**和原始值，不回句子：`fallbackReason` 为 `code` 或 `code:值`（如 `scroll-box-stuck:div`），说给人听的话由 App 查词典（`cli.pick.pageFallback.*`）。

`element.locate` / `hints.activate` 的拒绝（`{ok:false, error, by?}`）：`hidden`（不可见或无尺寸）、`disabled`（`disabled` / `:disabled` / `aria-disabled="true"`，`by` 为禁用它的祖先时给出）、`inert`（`by` 为带 `inert` 的祖先）、`offscreen`（与视口无交集；子帧元素的点在子帧可见区外）、`obscured`（中心点命中别的元素，`by` 为它）、`hit-test-unavailable`（页面无 `elementFromPoint`）、`stale-id`。

### 滚动区域

`scrollAreas: [{id, label, rect, moreAbove, moreBelow, moreLeft, moreRight, pagesAbove?, pagesBelow?, pagesLeft?, pagesRight?}]`：顶层 frame 里除整页外、在视口内可见（可见部分至少 24×24、没被盖住）、**某个方向还有内容**的滚动盒子，按可见面积从大到小，最多 6 个。

- 只看样式和尺寸：`scrollHeight`/`scrollWidth` 大于 `clientHeight`/`clientWidth`，且 `DomUtils.isScrollableByLayout`（`overflow` 为 `auto|scroll|overlay`）。不试滚，读取不改页面。整页（`body`、`documentElement`、`scrollingElement`）不算，仍由 `scroll` 报。
- `id` 与元素同一个 id 空间、同一套绑定：节点还在本文档就一直是这个 id，`element.resolve`、`hints.open {onlyIds}`、`page.scroll {in}` 都认。后台给子帧元素分 id 时避开这些 id。
- `label`：自己的可读名（`aria-label`、`aria-labelledby` 等），否则最近的带名 `dialog` / 区域 / 地标 / 分组（与元素 `context` 同一套规则），否则它里面或旁边（宽度与它相近的外层盒子里）的标题；都没有时为空。
- `rect` 是可见部分（顶层视口像素）。`pagesX` 是该方向还剩几屏（按盒子自身大小，一位小数），没有更多时不给。

### 子帧

`elements.list` 与 `page.read` 走同一个扇出读取：列出子帧、按父帧 `frames.list` 的 `<iframe>` 盒定位、逐帧读取后合并。读不到的帧不静默丢弃：

- `skippedFrames: [{frameId, url?, reason}]`：`getAllFrames` 不可用或失败（`frameId:"*"`）、帧加载出错、父帧读不到、嵌套超过 4 层、找不到可见 `<iframe>` 盒、子帧无应答。
- `guessedFrames: [{frameId, url, reason}]`：没有 `<iframe>` 的 `src` 与该帧 URL 相同，放进了第一个未配对的盒子——位置可能不对。

子帧元素的 `hints.activate` / `element.locate` / `element.input` 按 id 发到该帧，回复里的 `rect`、`viewportPoint` 加上帧偏移，`realClick` 用顶层窗口几何重算。已知限制：命中检查在子帧内部做，父文档盖在 `<iframe>` 上的遮挡看不到；`realClick` 按 100% 页面缩放换算（`screenX + (outerWidth−innerWidth)/2 + x`，`screenY + outerHeight−innerHeight−边框 + y`）。

## 事件

| event | data | 说明 |
|---|---|---|
| `hints.refreshed` | summary + `snapped` | 滚动后选中元素离开屏幕，跳到了最近的可见元素 |
| `hints.closed` | `reason`: `page-hidden` / `tab-changed` | 页面离开、用鼠标换了标签：DS Control 随之关闭选择层 |
