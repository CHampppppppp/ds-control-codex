// 片尾的二维码，指向网页 https://lunar13737.github.io/ds-control/（中英文同一个，网页自己按浏览器的语言选）。和九宫格宣传图用的是同一个码。
// 一行 29 格，写成十六进制；换了网址要重新生成，并真扫一次。
const ROWS = '1fc85f7f 1042a441 175a355d 1759f95d 1759935d 105de141 1fd5557f 001d5000 17c5ca7c 0e2b9771 136d7db0 18b617da 124c8c8c 1d839f71 065ff88c 00b64722 13532a8c 14a09e75 154ff5b4 1328b372 14fb49f7 00120f1f 1fc23b5c 105f4112 175a3df7 17535faf 175f287e 1044731a 1fd46864'.split(' ').map(h => parseInt(h, 16))
export const SIDE = 29, QUIET = 3 // 边上留三格白
/** 所有黑格的 [列, 行] */
export const CELLS = ROWS.flatMap((row, y) => Array.from({ length: SIDE }, (_, x) => [x, y]).filter(([x]) => row >> (SIDE - 1 - x) & 1))
