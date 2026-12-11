// Realistic but entirely fictional sample data, used only to demonstrate the
// design system's widgets and charts. No real health data appears in this app.

export const domainTokens = {
  activity: '#70AD8B',
  workouts: '#608DBB',
  heart: '#E36C7A',
  energy: '#E29A4E',
  sleep: '#9893D5',
  recovery: '#52AAA5',
  body: '#8192A6',
  nutrition: '#B3A16B',
} as const

export type DomainKey = keyof typeof domainTokens

function seriesFrom(base: number, amplitude: number, count: number, seed = 1) {
  const out: number[] = []
  let v = base
  for (let i = 0; i < count; i++) {
    v += Math.sin(i * 0.7 + seed) * amplitude * 0.4 + (Math.sin(i * 1.9 + seed) - 0.5) * amplitude * 0.3
    out.push(Math.round(v))
  }
  return out
}

export const restingHeartRate7d = seriesFrom(54, 4, 7, 1)
export const hrv30d = seriesFrom(62, 10, 30, 2)
export const steps14d = seriesFrom(8200, 2400, 14, 3).map((v) => Math.max(1800, v))
export const vo2max12mo = [41.2, 41.6, 42.0, 41.8, 42.4, 43.1, 43.0, 43.6, 44.0, 43.8, 44.3, 44.6]
export const sleepHours14d = seriesFrom(7.1, 1.1, 14, 4).map((v) => Math.round((v / 10 + 6.5) * 10) / 10)
export const bodyWeight90d = seriesFrom(78.4, 1.8, 24, 5).map((v) => Math.round((v / 10 + 70) * 10) / 10)
export const activeEnergy7d = seriesFrom(640, 180, 7, 6)
export const restingEnergy7d = [1680, 1695, 1670, 1702, 1688, 1675, 1690]

export const hrZones = [
  { zone: 'Z1 Recovery', minutes: 8, color: '#9ca3af' },
  { zone: 'Z2 Endurance', minutes: 32, color: domainTokens.recovery },
  { zone: 'Z3 Tempo', minutes: 18, color: domainTokens.activity },
  { zone: 'Z4 Threshold', minutes: 9, color: domainTokens.energy },
  { zone: 'Z5 Max', minutes: 3, color: domainTokens.heart },
]

export const sleepStages = [
  { stage: 'Awake', start: 0, end: 6, color: '#c4c4c9' },
  { stage: 'REM', start: 6, end: 38, color: domainTokens.sleep },
  { stage: 'Core', start: 38, end: 210, color: '#a9a4de' },
  { stage: 'Deep', start: 210, end: 260, color: '#6f6ab0' },
  { stage: 'Core', start: 260, end: 360, color: '#a9a4de' },
  { stage: 'REM', start: 360, end: 400, color: domainTokens.sleep },
  { stage: 'Core', start: 400, end: 430, color: '#a9a4de' },
  { stage: 'Awake', start: 430, end: 442, color: '#c4c4c9' },
]

export const macroSplit = [
  { label: 'Protein', value: 138, color: domainTokens.heart },
  { label: 'Carbs', value: 245, color: domainTokens.energy },
  { label: 'Fat', value: 86, color: domainTokens.nutrition },
]

export const elevationProfile = [12, 18, 24, 40, 55, 62, 58, 70, 88, 95, 90, 78, 60, 45, 32, 20, 14, 10]

export const activityCalendar = Array.from({ length: 84 }, (_, i) => {
  const v = Math.max(0, Math.round(Math.sin(i * 0.3) * 2 + (i % 5 === 0 ? 3 : 1) + (i % 11 === 0 ? -2 : 0)))
  return { day: i, value: v }
})

export const workoutTypeDistribution = [
  { label: 'Running', value: 42, color: domainTokens.workouts },
  { label: 'Cycling', value: 23, color: domainTokens.activity },
  { label: 'Strength', value: 18, color: domainTokens.body },
  { label: 'Swimming', value: 9, color: domainTokens.recovery },
  { label: 'Walking', value: 8, color: domainTokens.energy },
]

export const workoutsTable = [
  { date: 'Dec 6, 2026', type: 'Running', title: 'Morning Run', distance: '8.2 km', duration: '41:12', energy: '512 kcal', avgHr: '148 bpm' },
  { date: 'Dec 5, 2026', type: 'Strength', title: 'Upper Body', distance: '—', duration: '52:03', energy: '318 kcal', avgHr: '121 bpm' },
  { date: 'Dec 3, 2026', type: 'Cycling', title: 'Hill Repeats', distance: '34.6 km', duration: '1:12:40', energy: '876 kcal', avgHr: '152 bpm' },
  { date: 'Dec 1, 2026', type: 'Swimming', title: 'Pool Session', distance: '1.8 km', duration: '38:20', energy: '402 kcal', avgHr: '131 bpm' },
  { date: 'Nov 29, 2026', type: 'Running', title: 'Easy Recovery', distance: '5.0 km', duration: '28:45', energy: '298 kcal', avgHr: '129 bpm' },
  { date: 'Nov 28, 2026', type: 'Running', title: 'Morning Run', distance: '14.30 km', duration: '1:10:00', energy: '842 kcal', avgHr: '156 bpm' },
]

export const morningRunShare = {
  title: 'Morning Run',
  dateLabel: 'Nov 28, 2026 · 8:52 AM',
  device: 'Apple Watch Ultra 2',
  distance: '14.30 km',
  duration: '1h 10m',
  pace: '4:56 /km',
}

export const correlationExamples = [
  { label: 'HRV vs. sleep duration', r: 0.61 },
  { label: 'Resting HR vs. training load', r: -0.48 },
  { label: 'VO₂max vs. running pace', r: -0.72 },
  { label: 'Energy balance vs. weight change', r: 0.55 },
]
