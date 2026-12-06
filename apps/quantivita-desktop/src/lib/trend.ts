import type { TrendPoint } from './types'

export type WeeklyTrend = {
  label: string
  direction: 'up' | 'down' | 'flat'
}

/**
 * Compares the latest value in a daily series against the value ~7 days
 * earlier (or the earliest point, if the series is shorter than a week).
 */
export function weeklyTrend(points: TrendPoint[], formatDelta: (delta: number) => string): WeeklyTrend | undefined {
  const usable = points.filter((point) => point.value != null) as Array<{ date: string; value: number }>
  if (usable.length < 2) return undefined

  const latest = usable[usable.length - 1]
  const referenceIndex = usable.length > 7 ? usable.length - 8 : 0
  const reference = usable[referenceIndex]
  if (reference.date === latest.date) return undefined

  const delta = latest.value - reference.value
  if (Math.abs(delta) < 0.05) return { label: 'Flat vs last week', direction: 'flat' }

  return {
    label: `${formatDelta(delta)} vs last week`,
    direction: delta > 0 ? 'up' : 'down',
  }
}

export function seriesValues(points: TrendPoint[]): Array<number | null> {
  return points.map((point) => point.value)
}
