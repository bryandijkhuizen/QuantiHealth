import type { OverviewResponse, OverviewWorkout, SessionResponse, TrendPoint } from './types'

class ApiError extends Error {
  status: number

  constructor(status: number, message: string) {
    super(message)
    this.status = status
  }
}

async function getJson<T>(path: string): Promise<T> {
  const response = await fetch(path, { credentials: 'include' })
  if (!response.ok) {
    throw new ApiError(response.status, `${path} failed with ${response.status}`)
  }
  return (await response.json()) as T
}

export function getSession() {
  return getJson<SessionResponse>('/api/me/session')
}

export function getAuthConfig() {
  return getJson<{ appleEnabled: boolean }>('/api/auth/config')
}

export function appleSignInUrl() {
  const returnTo = encodeURIComponent(`${window.location.origin}/`)
  return `/auth/apple/start?return_to=${returnTo}`
}

type RawDailyEntry = {
  date: string
  hrvMs?: number | null
  sleepMinutes?: number | null
  restingHeartBpm?: number | null
  recoveryScore?: number | null
  steps?: number | null
  activeEnergyKcal?: number | null
  vo2Max?: number | null
}

type RawWorkout = {
  id: string
  title: string
  startTime: string | null
  durationMinutes: number
  energyKcal?: number | null
  totalEnergyKcal?: number | null
  distanceMeters?: number | null
  averageHeartRate?: number | null
}

type RawHealthResponse = {
  accountId: string
  updatedAt: string | null
  profile?: { bodyMassKg?: number | null }
  daily?: RawDailyEntry[]
  workouts?: RawWorkout[]
}

const TREND_DAYS = 30

function toTrend(daily: RawDailyEntry[], key: keyof RawDailyEntry): TrendPoint[] {
  return daily.slice(-TREND_DAYS).map((day) => {
    const value = day[key]
    return { date: day.date, value: typeof value === 'number' ? value : null }
  })
}

function toOverviewWorkout(workout: RawWorkout | undefined): OverviewWorkout | null {
  if (!workout) return null
  const distanceKm = workout.distanceMeters != null ? workout.distanceMeters / 1000 : null
  const paceMinPerKm = distanceKm && distanceKm > 0 ? workout.durationMinutes / distanceKm : null
  return {
    id: workout.id,
    title: workout.title,
    startTime: workout.startTime,
    durationMinutes: workout.durationMinutes,
    energyKcal: workout.energyKcal ?? workout.totalEnergyKcal ?? null,
    distanceKm,
    paceMinPerKm,
    averageHeartRate: workout.averageHeartRate ?? null,
  }
}

// The homeserver only exposes the raw synced metrics (/api/me/health); there is no
// backend aggregation endpoint. Build the dashboard's OverviewResponse shape here,
// the same way the homeserver's own bundled dashboard (public/script.js) does client-side.
export async function getOverview(): Promise<OverviewResponse> {
  const health = await getJson<RawHealthResponse>('/api/me/health')
  const daily = health.daily ?? []
  // workouts are returned newest-first.
  const latestWorkout = (health.workouts ?? [])[0]
  const latest = daily.at(-1)

  return {
    accountId: health.accountId,
    updatedAt: health.updatedAt,
    date: latest?.date ?? null,
    metrics: {
      activeEnergyKcal: latest?.activeEnergyKcal ?? null,
      restingHeartBpm: latest?.restingHeartBpm ?? null,
      hrvMs: latest?.hrvMs != null ? Math.round(latest.hrvMs * 10) / 10 : null,
      steps: latest?.steps != null ? Math.round(latest.steps) : null,
      sleepMinutes: latest?.sleepMinutes ?? null,
      bodyMassKg: health.profile?.bodyMassKg ?? null,
      recoveryScore: latest?.recoveryScore ?? null,
      vo2Max: latest?.vo2Max ?? null,
    },
    trends: {
      restingHeartBpm: toTrend(daily, 'restingHeartBpm'),
      sleepMinutes: toTrend(daily, 'sleepMinutes'),
      steps: toTrend(daily, 'steps'),
      activeEnergyKcal: toTrend(daily, 'activeEnergyKcal'),
    },
    latestWorkout: toOverviewWorkout(latestWorkout),
  }
}

export async function login(accountId: string, syncToken: string) {
  const response = await fetch('/api/accounts/login', {
    method: 'POST',
    credentials: 'include',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ accountId, syncToken }),
  })
  if (!response.ok) {
    const body = await response.json().catch(() => ({}))
    throw new ApiError(response.status, body.error || 'Sign-in failed')
  }
}

export async function logout() {
  await fetch('/api/logout', { method: 'POST', credentials: 'include' })
}

export { ApiError }
