#!/usr/bin/env node
// Writes the Windows icon from the Mac one (XP-201): node scripts/win/app-icon.mjs <out.ico>
//
// An .icns and an .ico are both lists of pictures; the PNG ones are copied as they are, so the two systems show the
// same drawing and there is no second file to keep in step. The Mac file holds 16 pixels in a form of its own (ARGB),
// which is left out: Windows scales the 32 down.
import { readFileSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const out = process.argv[2]
if (!out) { console.error('usage: node scripts/win/app-icon.mjs <out.ico>'); process.exit(64) }
const source = readFileSync(fileURLToPath(new URL('../../assets/AppIcon.icns', import.meta.url)))
const png = Buffer.from('89504e470d0a1a0a', 'hex')
const pictures = new Map()
for (let at = 8; at + 8 <= source.length;) {
  const length = source.readUInt32BE(at + 4)
  if (length < 8) throw new Error('AppIcon.icns: a broken entry')
  const data = source.subarray(at + 8, at + length)
  if (data.subarray(0, 8).equals(png)) {
    const width = data.readUInt32BE(16)
    if (width <= 256 && !pictures.has(width)) pictures.set(width, data)
  }
  at += length
}
const sizes = [...pictures.keys()].sort((a, b) => a - b)
if (!sizes.includes(32) || !sizes.includes(256)) throw new Error(`AppIcon.icns: no 32 and 256 pixel PNG (${sizes})`)
const head = Buffer.alloc(6 + 16 * sizes.length)
head.writeUInt16LE(1, 2)
head.writeUInt16LE(sizes.length, 4)
let offset = head.length
sizes.forEach((size, index) => {
  const entry = 6 + 16 * index, data = pictures.get(size)
  head[entry] = head[entry + 1] = size === 256 ? 0 : size
  head.writeUInt16LE(1, entry + 4)
  head.writeUInt16LE(32, entry + 6)
  head.writeUInt32LE(data.length, entry + 8)
  head.writeUInt32LE(offset, entry + 12)
  offset += data.length
})
writeFileSync(out, Buffer.concat([head, ...sizes.map(size => pictures.get(size))]))
console.log(`icon: ${sizes.join(', ')} pixels`)
