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

// The raw shapes below mirror what services/quantivita-mcp/server/src/server.js
// actually stores and returns from GET /api/me/health (readUserData / withCalibratedStrain).
// There is no backend aggregation endpoint for these domains (see lib/api.ts's getOverview
// comment), so every Phase 2 page derives its view from this one payload, client-side.

export type DailyEntry = {
  date: string
  restingHeartBpm?: number | null
  maxHeartBpm?: number | null
  hrvMs?: number | null
  sleepMinutes?: number | null
  sleepScore?: number | null
  recoveryScore?: number | null
  readinessScore?: number | null
  steps?: number | null
  activeEnergyKcal?: number | null
  basalEnergyKcal?: number | null
  bodyMassKg?: number | null
  respiratoryRate?: number | null
  oxygenSaturation?: number | null
  bodyTemperatureC?: number | null
  wristTemperatureC?: number | null
  vo2Max?: number | null
  vo2max?: number | null
  vo2MaxMlKgMin?: number | null
  cardioFitness?: number | null
  strainScore?: number | null
  strainLabel?: string | null
  dietaryEnergyKcal?: number | null
  dietaryProteinG?: number | null
  dietaryCarbohydratesG?: number | null
  dietaryFatG?: number | null
  dietaryWaterMl?: number | null
}

export type ExerciseSet = {
  weightKg: number | null
  totalWeightKg: number | null
  baseWeightKg: number | null
  addedWeightKg: number | null
  reps: number | null
  rir: number | null
  side: string | null
  isWarmup: boolean
  createdAt: string | null
}

export type ProgressaExercise = {
  id: string
  name: string
  muscleGroup?: string
  sets: ExerciseSet[]
}

export type ProgressaDetails = {
  exerciseCount: number
  totalSets: number
  totalVolumeKg: number
  hasVolumeData?: boolean
  exercises: ProgressaExercise[]
}

export type WorkoutSplit = {
  kilometer: number
  durationSeconds: number | null
  paceMinPerKm: number | null
  distanceMeters: number | null
}

export type WorkoutProvenance = {
  id: string
  title: string
  startTime: string
  sourceName: string
  provider: string
}

export type Workout = {
  id: string
  source?: string
  title: string
  typeCode?: number | null
  workoutType?: number | null
  type?: number | null
  startTime: string | null
  date?: string | null
  durationMinutes: number
  elapsedDurationMinutes?: number | null
  energyKcal?: number | null
  totalEnergyKcal?: number | null
  activeEnergyKcal?: number | null
  energyAvailable?: boolean
  distanceMeters?: number | null
  distanceAvailable?: boolean
  averageHeartRate?: number | null
  maxHeartRate?: number | null
  avgPowerWatts?: number | null
  maxPowerWatts?: number | null
  avgCadenceRpm?: number | null
  maxCadenceRpm?: number | null
  normalizedPowerWatts?: number | null
  kilometerSplits?: WorkoutSplit[]
  splits?: WorkoutSplit[]
  laps?: WorkoutSplit[]
  hasRoute?: boolean
  routePointCount?: number | null
  metricsNote?: string | null
  progressaDetails?: ProgressaDetails | null
  merge?: { sources?: WorkoutProvenance[] } | null
  duplicateSources?: WorkoutProvenance[]
}

export type HealthResponse = {
  accountId: string
  updatedAt: string | null
  profile?: { bodyMassKg?: number | null }
  daily?: DailyEntry[]
  workouts?: Workout[]
}

export type DateRangeId =
  | 'today'
  | 'yesterday'
  | '7d'
  | '30d'
  | '90d'
  | 'this-month'
  | 'this-year'
  | 'all'
  | 'custom'

export type DateRange = {
  id: DateRangeId
  from: string | null
  to: string | null
}
