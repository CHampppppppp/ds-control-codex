// TASTE-507 · the context panel's drawings for 设置 › 手柄 (registered by id; `blocks/context.tsx` has the classes).
import { registerDiagram } from '../blocks'

/** The voice coil: a coil, and the wave it sends out. */
registerDiagram('coil', () => <>
  <path className="l3" d="M36 60v48M48 54v60M60 60v48" />
  <path className="wl" d="M76 84c8-26 16-26 24 0s16 26 24 0" />
  <path className="al" d="M76 84c8-14 16-14 24 0s16 14 24 0 16-8 20 0" opacity=".55" />
  <circle className="a" cx="144" cy="84" r="5" />
</>)

/** A trigger: its travel, the wall partway down, and how far it is pressed. */
registerDiagram('trigger', () => <>
  <path className="l" d="M58 28h52v112H58z" />
  <path className="wl" d="M48 92h72" />
  <path className="w" d="M62 32h44v36H62z" />
  <path className="al" d="M130 32v52m-8-8 8 8 8-8" />
</>)

/** The light bar: the touchpad's two strips, lit. */
registerDiagram('light', () => <>
  <path className="l" d="M30 56h108v56H30z" />
  <path className="a" d="M30 50h30v4H30zM108 50h30v4h-30z" />
  <path className="al" d="M45 40v-12M123 40v-12M30 36l-8-8M138 36l8-8" />
  <path className="l3" d="M60 84h48" />
</>)

/** TASTE-508 · a stick from above: the dead zone in the middle, the edge, and a push toward it. */
registerDiagram('stick', () => <>
  <circle className="l" cx="84" cy="84" r="48" />
  <circle className="l3" cx="84" cy="84" r="12" />
  <circle className="w" cx="84" cy="84" r="20" />
  <path className="al" d="M96 72l26-26m-10 0h10v10" />
</>)

/** The touchpad: a finger's path across it, and the cursor's longer one above. */
registerDiagram('touchpad', () => <>
  <path className="l" d="M28 64h112v60H28z" />
  <path className="wl" d="M50 110c16-12 30-18 44-20" />
  <circle className="w" cx="94" cy="90" r="6" />
  <path className="al" d="M40 48c30-14 60-20 96-22" />
  <circle className="a" cx="136" cy="26" r="5" />
</>)

/** The web selection: a page, and the box drawn round the link it picks. */
registerDiagram('web', () => <>
  <path className="l" d="M26 32h116v104H26z" />
  <path className="l3" d="M26 48h116M40 70h60M40 90h44M40 110h70" />
  <path className="al" d="M34 82h58v16H34z" />
  <circle className="a" cx="92" cy="82" r="4" />
</>)

/** TASTE-510 · two Macs side by side, and the cursor going over the edge between them. */
registerDiagram('macs', () => <>
  <path className="l" d="M18 52h56v40H18zM94 52h56v40H94z" />
  <path className="l3" d="M36 100h20M112 100h20" />
  <path className="al" d="M62 72h44m-8-8 8 8-8 8" />
  <circle className="a" cx="62" cy="72" r="4" />
</>)
