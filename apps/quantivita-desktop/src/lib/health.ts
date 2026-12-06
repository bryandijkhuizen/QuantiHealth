import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { ApiError, getHealth } from './api'
import type { DailyEntry, HealthResponse, TrendPoint, Workout } from './types'

/**
 * Shared fetch-and-redirect-on-401 pattern used by every domain page: load
 * /api/me/health once, send signed-out users to /sign-in, otherwise expose
 * the raw payload for the page to derive its own view from.
 */
export function useHealthData() {
  const [health, setHealth] = useState<HealthResponse | null>(null)
  const [error, setError] = useState<string | null>(null)
  const navigate = useNavigate()

  useEffect(() => {
    let cancelled = false
    getHealth()
      .then((data) => {
        if (!cancelled) setHealth(data)
      })
      .catch((err) => {
        if (cancelled) return
        if (err instanceof ApiError && err.status === 401) {
          navigate('/sign-in', { replace: true })
          return
        }
        setError('Could not load your Quantivita data. Is the homeserver running?')
      })
    return () => {
      cancelled = true
    }
  }, [navigate])

  return { health, error }
}

export function sortedDaily(daily: DailyEntry[] | undefined): DailyEntry[] {
  return [...(daily ?? [])].filter((day) => day?.date).sort((a, b) => a.date.localeCompare(b.date))
}

export function sortedWorkouts(workouts: Workout[] | undefined): Workout[] {
  return [...(workouts ?? [])].sort((a, b) => (workoutTime(b) ?? 0) - (workoutTime(a) ?? 0))
}

export function workoutTime(workout: Workout): number | null {
  const value = workout.startTime || workout.date
  if (!value) return null
  const parsed = Date.parse(value)
  return Number.isFinite(parsed) ? parsed : null
}

export function workoutDate(workout: Workout): string | null {
  const time = workoutTime(workout)
  return time != null ? new Date(time).toISOString().slice(0, 10) : null
}

export function toSeries(daily: DailyEntry[], key: keyof DailyEntry): TrendPoint[] {
  return daily.map((day) => {
    const value = day[key]
    return { date: day.date, value: typeof value === 'number' ? value : null }
  })
}

/** Centered-enough trailing rolling average; matches the window size to the series length. */
export function rollingAverage(points: TrendPoint[], window: number): TrendPoint[] {
  return points.map((point, index) => {
    const start = Math.max(0, index - window + 1)
    const slice = points.slice(start, index + 1).filter((entry) => entry.value != null) as Array<{ date: string; value: number }>
    if (slice.length < Math.min(window, index + 1)) return { date: point.date, value: null }
    const average = slice.reduce((sum, entry) => sum + entry.value, 0) / slice.length
    return { date: point.date, value: average }
  })
}

export function seriesStats(points: TrendPoint[]) {
  const values = points.map((point) => point.value).filter((value): value is number => value != null)
  if (values.length === 0) return { latest: null, average: null, min: null, max: null }
  return {
    latest: values.at(-1) ?? null,
    average: values.reduce((sum, value) => sum + value, 0) / values.length,
    min: Math.min(...values),
    max: Math.max(...values),
  }
}

// Mirrors server.js's vo2MaxFor() first-numeric-field fallback (a plain lookup, no
// derivation), so the client doesn't need a backend round trip for this value.
export function vo2MaxOf(day: DailyEntry | null | undefined): number | null {
  if (!day) return null
  const candidates = [day.vo2Max, day.vo2max, day.vo2MaxMlKgMin, day.cardioFitness]
  for (const value of candidates) {
    if (typeof value === 'number' && Number.isFinite(value)) return value
  }
  return null
}

// Mirrors server.js's activityTitleForCode()/workoutDisplayTitle().
const ACTIVITY_TITLES: Record<number, string> = {
  1: 'Running',
  2: 'Walking',
  3: 'Cycling',
  4: 'Swimming',
  5: 'Strength Training',
  6: 'HIIT',
  7: 'Yoga',
  8: 'Hiking',
  9: 'Elliptical',
  10: 'Rowing',
  11: 'Rock Climbing',
  12: 'Pilates',
  13: 'Dance',
  14: 'Stair Climbing',
  15: 'Tennis',
  16: 'Soccer',
  17: 'Basketball',
  18: 'Core Training',
  19: 'Paddling',
}

export function workoutTypeCode(workout: Workout): number | null {
  const value = workout.typeCode ?? workout.workoutType ?? workout.type
  return typeof value === 'number' ? Math.round(value) : null
}

export function workoutTypeLabel(workout: Workout): string {
  const code = workoutTypeCode(workout)
  return (code != null && ACTIVITY_TITLES[code]) || 'Workout'
}

export function workoutTitle(workout: Workout): string {
  const title = (workout.title || '').trim()
  if (title && !/^(workout|quantivita workout|healthkit workout|apple health workout)$/i.test(title)) {
    return title
  }
  return workoutTypeLabel(workout)
}

export function workoutDistanceKm(workout: Workout): number | null {
  return workout.distanceMeters != null && workout.distanceMeters > 0 ? workout.distanceMeters / 1000 : null
}

export function workoutPaceMinPerKm(workout: Workout): number | null {
  const distanceKm = workoutDistanceKm(workout)
  if (!distanceKm || distanceKm <= 0 || !workout.durationMinutes) return null
  return workout.durationMinutes / distanceKm
}

export function workoutEnergyKcal(workout: Workout): number | null {
  return workout.energyKcal ?? workout.totalEnergyKcal ?? null
}

export function workoutSourceLabel(workout: Workout): string {
  switch (workout.source) {
    case 'progressa':
      return 'Progressa'
    case 'quantivita':
      return 'Apple Health'
    default:
      return workout.source ? workout.source : 'Apple Health'
  }
}

export function isStrengthWorkout(workout: Workout): boolean {
  return Boolean(workout.progressaDetails)
}

export function splitsOf(workout: Workout): Array<{ kilometer: number; durationSeconds: number | null; paceMinPerKm: number | null; distanceMeters: number | null }> {
  return workout.kilometerSplits ?? workout.splits ?? workout.laps ?? []
}

export function volumeByMuscleGroup(workout: Workout): Array<{ muscleGroup: string; volumeKg: number }> {
  const totals = new Map<string, number>()
  for (const exercise of workout.progressaDetails?.exercises ?? []) {
    const group = exercise.muscleGroup?.trim() || 'Unspecified'
    const volume = exercise.sets.reduce((sum, set) => sum + (set.weightKg ?? 0) * (set.reps ?? 0), 0)
    totals.set(group, (totals.get(group) ?? 0) + volume)
  }
  return [...totals.entries()].map(([muscleGroup, volumeKg]) => ({ muscleGroup, volumeKg })).sort((a, b) => b.volumeKg - a.volumeKg)
}

// Section 9's Total Energy Expenditure = Active Energy + Resting Energy. Returns null
// (rather than falling back to active-only) when either side is missing, so the UI
// never silently understates the total.
export function totalEnergyExpenditureKcal(day: DailyEntry): number | null {
  if (day.activeEnergyKcal == null || day.basalEnergyKcal == null) return null
  return day.activeEnergyKcal + day.basalEnergyKcal
}

// Section 9's Energy Balance = Dietary Energy Intake - Total Energy Expenditure.
export function energyBalanceKcal(day: DailyEntry): number | null {
  const total = totalEnergyExpenditureKcal(day)
  if (total == null || day.dietaryEnergyKcal == null) return null
  return day.dietaryEnergyKcal - total
}

/** Running sum of a trend's values, skipping (not zero-filling) days with no value. */
export function cumulativeSeries(points: TrendPoint[]): TrendPoint[] {
  let running = 0
  let hasAny = false
  return points.map((point) => {
    if (point.value == null) return { date: point.date, value: hasAny ? running : null }
    hasAny = true
    running += point.value
    return { date: point.date, value: running }
  })
}

/** Sums each workout's energy onto its calendar date, for "workout vs. non-workout" energy splits. */
export function workoutEnergyByDate(workouts: Workout[]): Map<string, number> {
  const totals = new Map<string, number>()
  for (const workout of workouts) {
    const date = workoutDate(workout)
    const energy = workoutEnergyKcal(workout)
    if (!date || energy == null) continue
    totals.set(date, (totals.get(date) ?? 0) + energy)
  }
  return totals
}

/** Sums each workout's active duration onto its calendar date, as a simple training-load proxy. */
export function trainingMinutesByDate(workouts: Workout[]): Map<string, number> {
  const totals = new Map<string, number>()
  for (const workout of workouts) {
    const date = workoutDate(workout)
    if (!date || !workout.durationMinutes) continue
    totals.set(date, (totals.get(date) ?? 0) + workout.durationMinutes)
  }
  return totals
}

export type PeriodTrend = { label: string; direction: 'up' | 'down' | 'flat' }

/** The "trend compared with the previous period" comparison from section 8's metric detail spec. */
export function comparePeriods(current: number | null, previous: number | null, formatDelta: (delta: number) => string): PeriodTrend | undefined {
  if (current == null || previous == null) return undefined
  const delta = current - previous
  if (Math.abs(delta) < 0.05) return { label: 'Flat vs previous period', direction: 'flat' }
  return { label: `${formatDelta(delta)} vs previous period`, direction: delta > 0 ? 'up' : 'down' }
}

// Epley formula; flagged as an estimate everywhere it's shown.
export function estimatedOneRepMax(weightKg: number, reps: number): number {
  if (reps <= 0) return weightKg
  return weightKg * (1 + reps / 30)
}

export function formatDurationMinutes(minutes: number | null | undefined): string {
  if (minutes == null) return '—'
  const hours = Math.floor(minutes / 60)
  const remaining = Math.round(minutes % 60)
  return hours > 0 ? `${hours}h ${remaining}m` : `${remaining}m`
}

export function formatPaceMinPerKm(paceMinPerKm: number | null): string {
  if (paceMinPerKm == null) return '—'
  const minutes = Math.floor(paceMinPerKm)
  const seconds = Math.round((paceMinPerKm - minutes) * 60)
  return `${minutes}:${String(seconds).padStart(2, '0')}/km`
}

/** Rest time before each set, computed from set timestamps (null when timestamps are missing). */
export function restSecondsBeforeSets(sets: Array<{ createdAt: string | null }>): Array<number | null> {
  return sets.map((set, index) => {
    if (index === 0) return null
    const previous = sets[index - 1]
    if (!set.createdAt || !previous.createdAt) return null
    const delta = (Date.parse(set.createdAt) - Date.parse(previous.createdAt)) / 1000
    return Number.isFinite(delta) && delta >= 0 ? Math.round(delta) : null
  })
}

export function formatWorkoutDateTime(workout: Workout): string {
  const time = workoutTime(workout)
  if (time == null) return '—'
  return new Date(time).toLocaleString(undefined, { month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit' })
}
