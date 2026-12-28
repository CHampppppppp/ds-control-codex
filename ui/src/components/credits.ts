// TASTE-517 · 致谢: every source DS Control takes from, one entry each (issue A1: none left out). Names, holders,
// licences and what we took are in the dictionary (`attribution.credit.<id>.name` / `.status`). An address is filled in only
// where this repository itself records it (THIRD_PARTY_NOTICES.md, samples/haptics/ahap,
// ui/package-lock.json); everything else is `null` and shows 「地址待维护人确认」 — never guessed.

export type CreditGroup = 'code' | 'assets' | 'reference' | 'runtime'

export interface Credit {
  id: string
  group: CreditGroup
  /** The source's address as this repository records it, or null when the maintainer still has to confirm it. */
  address: string | null
}

export const creditGroups: readonly CreditGroup[] = ['code', 'assets', 'reference', 'runtime']

const npm = (path: string) => `https://registry.npmjs.org/${path}`

export const credits: readonly Credit[] = [
  // Code and interface taken in.
  { id: 'codexController', group: 'code', address: 'https://github.com/ParthJadhav/codex-controller/tree/8935a0ded29de7fc7f0399447b0a7de7aa8a2eb8' },
  { id: 'hapticDesigner', group: 'code', address: 'https://github.com/Jellybit/DualSense-Haptic-Designer' },
  { id: 'dualsenseAudio', group: 'code', address: null },
  { id: 'vimium', group: 'code', address: null },
  { id: 'opus', group: 'code', address: null },
  // Models, pictures and sounds.
  { id: 'controllerModel', group: 'assets', address: 'https://sketchfab.com/3d-models/playstation-5-dualsense-878c1f882808477ab81c2fe86d5a3936' },
  { id: 'inputIcons', group: 'assets', address: 'https://kenney.nl/assets/input-prompts' },
  { id: 'ahapSamples', group: 'assets', address: 'https://github.com/apple/unityplugins' },
  { id: 'kokoro', group: 'assets', address: 'https://huggingface.co/hexgrad/Kokoro-82M' },
  { id: 'misaki', group: 'assets', address: 'https://github.com/hexgrad/misaki' },
  { id: 'sfSymbols', group: 'assets', address: null },
  // Read, not copied.
  { id: 'daisy', group: 'reference', address: 'https://github.com/localcc/Daisy/tree/fa3439a3a6d4a981ccb609216d66575f5258789c' },
  { id: 'nielk1', group: 'reference', address: 'https://gist.github.com/Nielk1/6d54cc2c00d2201ccb8c2720ad7538db/f73a299fdc52f43be84d39e62734192ad82bb393' },
  { id: 'appleTrigger', group: 'reference', address: 'https://developer.apple.com/documentation/gamecontroller/gcdualsenseadaptivetrigger' },
  // What the page runs on (the locked package, as ui/package-lock.json resolves it).
  { id: 'react', group: 'runtime', address: npm('react/-/react-19.2.8.tgz') },
  { id: 'reactDom', group: 'runtime', address: npm('react-dom/-/react-dom-19.2.8.tgz') },
  { id: 'three', group: 'runtime', address: npm('three/-/three-0.185.1.tgz') },
  { id: 'motion', group: 'runtime', address: npm('motion/-/motion-14.14.0.tgz') },
  { id: 'radixDropdown', group: 'runtime', address: npm('@radix-ui/react-dropdown-menu/-/react-dropdown-menu-2.2.1.tgz') },
  { id: 'radixSlot', group: 'runtime', address: npm('@radix-ui/react-slot/-/react-slot-1.5.0.tgz') },
  { id: 'radixSwitch', group: 'runtime', address: npm('@radix-ui/react-switch/-/react-switch-1.4.1.tgz') },
  { id: 'radixTooltip', group: 'runtime', address: npm('@radix-ui/react-tooltip/-/react-tooltip-1.4.1.tgz') },
  { id: 'cva', group: 'runtime', address: npm('class-variance-authority/-/class-variance-authority-0.7.1.tgz') },
  { id: 'clsx', group: 'runtime', address: npm('clsx/-/clsx-2.1.1.tgz') },
  { id: 'tailwindMerge', group: 'runtime', address: npm('tailwind-merge/-/tailwind-merge-3.7.0.tgz') },
  { id: 'lucide', group: 'runtime', address: npm('lucide-react/-/lucide-react-1.26.0.tgz') },
  { id: 'markdownToolbar', group: 'runtime', address: npm('@github/markdown-toolbar-element/-/markdown-toolbar-element-2.2.3.tgz') },
  { id: 'marked', group: 'runtime', address: npm('marked/-/marked-18.1.3.tgz') },
]
