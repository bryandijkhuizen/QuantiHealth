export type DomainId =
  | 'overview'
  | 'activity'
  | 'workouts'
  | 'heart'
  | 'energy'
  | 'sleep'
  | 'recovery'
  | 'body'
  | 'nutrition'
  | 'data-explorer'

export type NavItem = {
  id: DomainId | 'settings'
  label: string
  path: string
  accentVar: string | null
}

// Order and labels from docs/quantivita-desktop-vision.md section 3 ("Navigation").
// Domain accent colors from section 4; Overview, Data Explorer and Settings stay neutral.
export const NAV_ITEMS: NavItem[] = [
  { id: 'overview', label: 'Overview', path: '/', accentVar: null },
  { id: 'activity', label: 'Activity', path: '/activity', accentVar: '--qv-domain-activity' },
  { id: 'workouts', label: 'Workouts', path: '/workouts', accentVar: '--qv-domain-workouts' },
  { id: 'heart', label: 'Heart', path: '/heart', accentVar: '--qv-domain-heart' },
  { id: 'energy', label: 'Energy', path: '/energy', accentVar: '--qv-domain-energy' },
  { id: 'sleep', label: 'Sleep', path: '/sleep', accentVar: '--qv-domain-sleep' },
  { id: 'recovery', label: 'Recovery', path: '/recovery', accentVar: '--qv-domain-recovery' },
  { id: 'body', label: 'Body', path: '/body', accentVar: '--qv-domain-body' },
  { id: 'nutrition', label: 'Nutrition', path: '/nutrition', accentVar: '--qv-domain-nutrition' },
  { id: 'data-explorer', label: 'Data Explorer', path: '/data-explorer', accentVar: null },
]

export const SETTINGS_ITEM: NavItem = { id: 'settings', label: 'Settings', path: '/settings', accentVar: null }
