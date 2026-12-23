import type { DomainId } from './domains'

/** Set by Vite from package.json (see vite.config.ts). */
declare const __APP_VERSION__: string

export const APP_VERSION: string = __APP_VERSION__

/** One line in the "What's New" dialog shown once after an update. */
export type WhatsNewItem = {
  icon: DomainId | 'settings'
  title: string
  detail: string
}

/** Release notes for one version (package.json "version"). */
export type WhatsNewRelease = {
  version: string
  items: WhatsNewItem[]
}

/**
 * Plain-language release notes, newest first. Add an entry for every version that is
 * deployed; a version without an entry shows no dialog.
 */
export const WHATS_NEW: WhatsNewRelease[] = [
  {
    version: '0.1.0',
    items: [
      {
        icon: 'overview',
        title: 'Your health at a glance',
        detail: 'Overview shows your key numbers with their recent trend. Click one to see more.',
      },
      {
        icon: 'workouts',
        title: 'Workouts in detail',
        detail: 'Browse your workouts and open one to see everything that was recorded.',
      },
      {
        icon: 'sleep',
        title: 'Heart, energy, sleep and recovery',
        detail: 'Each has its own page with charts over the period you choose.',
      },
    ],
  },
]

const LAST_SEEN_KEY = 'whatsNew.lastSeenVersion'

type Store = Pick<Storage, 'getItem' | 'setItem'>

function browserStore(): Store | null {
  try {
    return window.localStorage
  } catch {
    // Storage can be blocked; then the dialog simply never appears by itself.
    return null
  }
}

export function releaseFor(version: string, releases: WhatsNewRelease[] = WHATS_NEW): WhatsNewRelease | null {
  return releases.find((release) => release.version === version) ?? null
}

export function markSeen(version: string = APP_VERSION, store: Store | null = browserStore()): void {
  try {
    store?.setItem(LAST_SEEN_KEY, version)
  } catch {
    // Nothing to do: a full or blocked store only means the dialog may show again.
  }
}

/**
 * The notes to show now, or null. Shown once per version. A browser that has never seen
 * the app before and a version without notes are marked seen silently.
 */
export function pendingRelease(
  version: string = APP_VERSION,
  releases: WhatsNewRelease[] = WHATS_NEW,
  store: Store | null = browserStore(),
): WhatsNewRelease | null {
  if (!store) return null
  const lastSeen = store.getItem(LAST_SEEN_KEY)
  if (lastSeen === version) return null
  const release = releaseFor(version, releases)
  if (lastSeen === null || !release || release.items.length === 0) {
    markSeen(version, store)
    return null
  }
  return release
}
