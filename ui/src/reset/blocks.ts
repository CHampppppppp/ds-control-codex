// AC-SAFE: which blocks a 恢复默认 offers, and which a settings tab's own 恢复默认 puts back.
import { resetBlocks, resetBlocksOffByDefault, type ResetBlock } from '../contracts/reset'
import type { SettingsTab } from '../settings/registry'

export const defaultResetBlocks: ResetBlock[] = resetBlocks.filter(block => !resetBlocksOffByDefault.includes(block))

/** A settings tab's 恢复默认: the blocks its cards show, nothing else. */
export const tabResetBlocks: Record<SettingsTab, ResetBlock[]> = {
  controller: ['haptics', 'light', 'triggers', 'ownership'],
  input: ['input'],
  // The agent's own block is not one the page offers (a safety setting: put back through its own confirmation).
  agent: [],
  handoff: ['handoff'],
  general: ['microphone', 'appearance'],
  reminders: ['reminders'],
}
