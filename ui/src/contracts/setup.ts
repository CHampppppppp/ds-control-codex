// CFG-SETUP: the whole Setup and per-app Profiles as packages with their assets (AppBridge+Setup.swift). The App does
// all the file work and every check; the page asks, shows the preview, and confirms.

/** What an import would change, before anything is changed. */
export interface SetupPreview {
  token: string
  /** `backup`: going back to one of this Mac's backups. */
  kind: 'setup' | 'profile' | 'backup'
  name: string
  createdAt: string
  /** The package's size in bytes and how many assets it carries. */
  bytes: number
  assets: number
  /** Top-level configuration blocks that change (`parameters`, `haptics`, `reminders`…). */
  blocks: string[]
  apps: { added: string[]; changed: string[]; removed: string[] }
  /** Whole Setup: assets of the same path whose content the import replaces (they are in the backup). */
  replacedAssets?: string[]
  /** Profile: the app, whether it already has a Profile here, what was renamed to avoid a clash, what was reused. */
  app?: string
  replacesProfile?: boolean
  renamed?: { kind: string; from: string; to: string }[]
  reused?: string[]
  /** Restore: the backup's id. */
  backup?: string
}
export interface SetupBackup { id: string; createdAt: string; bytes: number; assets: number }

export interface SetupCommands {
  setupExport: { payload: { kind: 'setup' | 'profile'; format: 'zip' | 'folder'; app?: string; name?: string }; result: { saved: boolean; file?: string } }
  setupOpen: { payload: Record<string, never>; result: { preview: SetupPreview | null } }
  setupBackups: { payload: Record<string, never>; result: { backups: SetupBackup[]; keep: number } }
  setupRestore: { payload: { id: string }; result: { preview: SetupPreview } }
  setupImport: { payload: { token: string }; result: { backup: string } }
  setupCancel: { payload: { token: string }; result: Record<string, never> }
}
