// 灯光的颜色是内容（自带色），不是界面的颜色，所以不从主题拿（TASTE-212）：
// 它们是玩家给手柄上的灯选的颜色，要原样发给手柄；预览里的色块和亮度图也用这个颜色画，
// 因为画的就是「灯会亮成什么样」。换主题时它们不变，就像照片不跟着主题变。
// 界面自己的颜色（图的底、网格、线宽）在 theme/pens.ts。

/** 手柄好选的几种颜色（也可以直接填 #rrggbb 或用取色器）。名字在字典的 `color.<id>.name`。 */
export const palette = [
  { id: 'red', value: '#ff0000' }, { id: 'orange', value: '#ff7300' }, { id: 'pureYellow', value: '#ffff00' }, { id: 'green', value: '#00ff00' }, { id: 'cyan', value: '#00ffff' },
  { id: 'deepBlue', value: '#004dff' }, { id: 'violet', value: '#8c00ff' }, { id: 'magenta', value: '#ff00ff' }, { id: 'white', value: '#ffffff' },
] as const

/** 灯灭：没有颜色可沿用时灯就是黑的。 */
export const LIGHT_OFF = '#000000'
/** 玩家灯亮着：手柄上那五颗只有白色。 */
export const PLAYER_LIT = '#ffffff'
