import type { DateRange, DateRangeId } from './types'

// Preset list from docs/quantivita-desktop-vision.md section 17 ("Date selection").
export const DATE_RANGE_PRESETS: Array<{ id: DateRangeId; label: string }> = [
  { id: 'today', label: 'Today' },
  { id: 'yesterday', label: 'Yesterday' },
  { id: '7d', label: 'Last 7 days' },
  { id: '30d', label: 'Last 30 days' },
  { id: '90d', label: 'Last 90 days' },
  { id: 'this-month', label: 'This month' },
  { id: 'this-year', label: 'This year' },
  { id: 'all', label: 'All time' },
  { id: 'custom', label: 'Custom range' },
]

export const DEFAULT_RANGE: DateRange = { id: '30d', from: null, to: null }

function toIsoDate(date: Date): string {
  return date.toISOString().slice(0, 10)
}

function addDays(date: Date, days: number): Date {
  const next = new Date(date)
  next.setDate(next.getDate() + days)
  return next
}

/** Resolves a preset (or custom) range to concrete [from, to] ISO date bounds, inclusive. */
export function resolveRange(range: DateRange, today: Date = new Date()): { from: string | null; to: string | null } {
  const todayIso = toIsoDate(today)
  switch (range.id) {
    case 'today':
      return { from: todayIso, to: todayIso }
    case 'yesterday': {
      const yesterday = toIsoDate(addDays(today, -1))
      return { from: yesterday, to: yesterday }
    }
    case '7d':
      return { from: toIsoDate(addDays(today, -6)), to: todayIso }
    case '30d':
      return { from: toIsoDate(addDays(today, -29)), to: todayIso }
    case '90d':
      return { from: toIsoDate(addDays(today, -89)), to: todayIso }
    case 'this-month':
      return { from: `${todayIso.slice(0, 7)}-01`, to: todayIso }
    case 'this-year':
      return { from: `${todayIso.slice(0, 4)}-01-01`, to: todayIso }
    case 'all':
      return { from: null, to: null }
    case 'custom':
      return { from: range.from, to: range.to }
    default:
      return { from: null, to: null }
  }
}

export function rangeLabel(range: DateRange): string {
  if (range.id === 'custom' && range.from && range.to) return `${range.from} – ${range.to}`
  return DATE_RANGE_PRESETS.find((preset) => preset.id === range.id)?.label ?? 'All time'
}

/**
 * The immediately preceding period of the same length, for the "Trend
 * compared with the previous period" comparison from section 8's metric
 * detail page spec. Returns null for "All time", which has no prior period.
 */
export function previousRange(range: DateRange, today: Date = new Date()): { from: string; to: string } | null {
  const { from, to } = resolveRange(range, today)
  if (!from || !to) return null
  const spanDays = Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000) + 1
  const previousTo = new Date(Date.parse(`${from}T00:00:00Z`))
  previousTo.setDate(previousTo.getDate() - 1)
  const previousFrom = new Date(previousTo)
  previousFrom.setDate(previousFrom.getDate() - (spanDays - 1))
  return { from: toIsoDate(previousFrom), to: toIsoDate(previousTo) }
}

export function filterByDate<T>(items: T[], range: DateRange, dateOf: (item: T) => string | null | undefined): T[] {
  const { from, to } = resolveRange(range)
  if (!from && !to) return items
  return items.filter((item) => {
    const date = dateOf(item)
    if (!date) return true
    if (from && date < from) return false
    if (to && date > to) return false
    return true
  })
}
