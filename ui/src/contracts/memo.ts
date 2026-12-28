// CFG-CORE · 随手记: recordings, notes and the repositories they are raised to.
export interface MemoPending { id: string; time: string; stamp: string; seconds: number; state: 'processing' | 'ready' | 'failed'; text: string | null; error: string | null; engine?: string | null
  progress?: { stage: string; fraction: number | null; text: string } | null
  /** Design VOICE R16: typed into the side panel by the voice input method; the panel saves it, not this window. */
  typed?: boolean }
/** `name` and the rest are there while a note is loaded; `rate` (0.5–2) always. */
export interface MemoPlayer { rate: number; name?: string; playing?: boolean; position?: number; duration?: number }
export interface Memo { folder: string; tags: string[]; recording: { id: string; since: number } | null; pending: MemoPending[]
  player?: MemoPlayer | null; retranscribed?: { name: string; text: string | null; error: string | null; engine?: string | null } | null
  repositories?: MemoRepository[]; feedback?: boolean; tidy?: MemoTidy | null; issues?: { raising: string[]; error: { name: string; error: string } | null; done?: MemoIssueDone | null } }
/**
 * How the last issue attempt ended. `note` is the note's id: tidying may rename the file before the note is raised, so
 * the review window waits by it.
 */
export interface MemoIssueDone { id: number; name: string; note?: string | null; link: string | null; error: string | null; notice?: string | null }
/** Design VOICE R8: where a note can be raised as an issue, through the user's own gh / glab sign-in. */
export interface MemoRepository { id: string; kind: 'gitlab' | 'github'; host: string; path: string; label: string; builtIn?: boolean }
/** GITHUB-START: whether a note can be raised to a repository with what this computer has (`IssueAccess` in the app). */
export interface IssueAccess { state: 'ready' | 'missing' | 'signedOut' | 'failed'; kind?: 'gitlab' | 'github'; host?: string }
/** Design VOICE §9: one note in the notes tab's list; `text` is the start of the note. */
export interface MemoSummary { name: string; title: string; time: string; seconds: number; tags: string[]; text: string; modified: number; issues?: string[]
  /** AC-COVER B9: the note's id (from its front matter). */
  id?: string | null
  /** AC-COVER B10: how its tidying went, when it was queued for one. */
  tidy?: MemoTidyNote | null }
export interface MemoNote { title: string; seconds: number; tags: string[]; text: string; audio: boolean; modified: number; issues?: string[] }
/** Seconds one value (0–1) of a recording's shape covers (`SoundPeaks.shapeCell` in the app), for a note (`memoShape`) and for the panel. */
export const shapeCell = 0.05
/**
 * AC-COVER B10: one note's tidying. `raise` is the repository it waits to be raised to (asked after a failure); `agent`
 * the Agent that last tried it.
 */
export interface MemoTidyNote { state: 'waiting' | 'running' | 'tidied' | 'failed'; reason: string | null; detail?: string | null; raise: string | null; agent?: string | null }
/** One model an Agent offers for tidying, with optional per-model reasoning effort levels. */
export interface MemoTidyModel { id: string; efforts?: string[] | null }
/**
 * AC-COVER B10: an Agent that can tidy, or why it cannot (`reason`: noDsctl, noCommand, noSkill, sandbox); `signIn` is the
 * command that signs it in, in Terminal.
 */
export interface MemoTidyAgent { id: string; available: boolean; reason: string | null; signIn?: string | null
  models?: MemoTidyModel[]; efforts?: string[]; modelsWarning?: string | null }
/**
 * AC-COVER B10: 录完自动整理. `effective` is on and confirmed on the controller; `unconfirmed` is on in `local.json`
 * without that. `asking` is the Agent a confirmation waits for; `last` how the last one ended. `notes` has the notes
 * not yet tidied (`running` the one being tidied).
 */
export interface MemoTidy { enabled: boolean; agent: string | null; model?: string | null; effort?: string | null
  modelIssue?: string | null; effortIssue?: string | null
  effective: boolean; unconfirmed: boolean; instructions: string
  asking: string | null; last: { outcome: string; reason?: string; detail?: string; subject?: string; agent: string; at: number } | null
  agents: MemoTidyAgent[]; unavailable: string | null; notes?: Record<string, MemoTidyNote | null>; running?: string | null }
/** AC-COVER B10: a note's version 1, what it said before `dsctl` first changed it. */
export interface MemoOriginal { title: string; text: string; tags: string[]; saved: number }
