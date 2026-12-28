// FEEL-OWNER: who each part of the configuration belongs to, so that what served a function, a trigger or a Profile goes
// when that does. The same list as Sources/DSConfig/Belongings.swift, where each row's reason is; both are held to
// `belongings` in `feels.cases.json`.

/**
 * `profile`: an App's Profile. `place`: the function at one place. `trigger`: all functions on one trigger. `uses`:
 * whatever names it (an unnamed shortcut). `shared`: nobody (a library, a table by state, a choice about the App itself).
 */
export type Owner = 'profile' | 'place' | 'trigger' | 'uses' | 'shared'
export interface Belonging { path: string; owner: Owner; perApp?: true }

export const belongings: Belonging[] = [
  { path: 'apps', owner: 'profile', perApp: true },
  { path: 'haptics.bindings', owner: 'place' }, { path: 'haptics.appBindings', owner: 'place', perApp: true },
  { path: 'triggerEffects.global', owner: 'trigger' }, { path: 'triggerEffects.apps', owner: 'trigger', perApp: true },
  { path: 'light.apps', owner: 'profile', perApp: true },
  { path: 'macros', owner: 'uses' },
  { path: 'haptics.cues', owner: 'shared' }, { path: 'haptics.materials', owner: 'shared' }, { path: 'triggerEffects.library', owner: 'shared' },
  { path: 'haptics.events', owner: 'shared' }, { path: 'triggerUses', owner: 'shared' },
  { path: 'light.states', owner: 'shared' }, { path: 'light.priority', owner: 'shared' }, { path: 'light.agent', owner: 'shared' },
  { path: 'reminders.items', owner: 'shared' },
  { path: 'handBack', owner: 'shared', perApp: true }, { path: 'agent.apps', owner: 'shared', perApp: true },
]

/** Everything one Profile is: its layer (`apps`, first) and the per-App tables that are deleted, copied and moved with it. */
export const profileTables: string[][] = belongings.filter(item => item.perApp && item.owner !== 'shared').map(item => item.path.split('.'))
