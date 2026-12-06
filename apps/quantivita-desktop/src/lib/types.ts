export type TrendPoint = {
  date: string
  value: number | null
}

export type OverviewWorkout = {
  id: string
  title: string
  startTime: string | null
  durationMinutes: number
  energyKcal: number | null
  distanceKm: number | null
  paceMinPerKm: number | null
  averageHeartRate: number | null
}

export type OverviewResponse = {
  accountId: string
  updatedAt: string | null
  date: string | null
  metrics: {
    activeEnergyKcal: number | null
    restingHeartBpm: number | null
    hrvMs: number | null
    steps: number | null
    sleepMinutes: number | null
    bodyMassKg: number | null
    recoveryScore: number | null
    vo2Max: number | null
  }
  trends: {
    restingHeartBpm: TrendPoint[]
    sleepMinutes: TrendPoint[]
    steps: TrendPoint[]
    activeEnergyKcal: TrendPoint[]
  }
  latestWorkout: OverviewWorkout | null
}

export type SessionResponse = {
  signedIn: boolean
  accountId: string | null
}
