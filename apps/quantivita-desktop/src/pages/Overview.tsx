import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { AppLayout } from '../components/layout/AppLayout'
import { CardGrid } from '../components/widgets/Card'
import { LineChartCard } from '../components/widgets/LineChartCard'
import { MetricWidget } from '../components/widgets/MetricWidget'
import { WorkoutSummaryCard } from '../components/widgets/WorkoutSummaryCard'
import { ApiError, getOverview } from '../lib/api'
import { weeklyTrend, seriesValues } from '../lib/trend'
import type { OverviewResponse } from '../lib/types'
import styles from './Overview.module.css'

function formatHeaderDate(date: string | null) {
  if (!date) return ''
  const parsed = new Date(`${date}T00:00:00`)
  if (Number.isNaN(parsed.getTime())) return date
  return parsed.toLocaleDateString(undefined, { weekday: 'long', month: 'long', day: 'numeric' })
}

function formatSleep(minutes: number | null) {
  if (minutes == null) return '—'
  const hours = Math.floor(minutes / 60)
  const remaining = Math.round(minutes % 60)
  return `${hours}h ${remaining}m`
}

export function OverviewPage() {
  const [overview, setOverview] = useState<OverviewResponse | null>(null)
  const [error, setError] = useState<string | null>(null)
  const navigate = useNavigate()

  useEffect(() => {
    let cancelled = false
    getOverview()
      .then((data) => {
        if (!cancelled) setOverview(data)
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

  if (error) {
    return (
      <AppLayout title="Overview">
        <div className={styles.state}>{error}</div>
      </AppLayout>
    )
  }

  if (!overview) {
    return (
      <AppLayout title="Overview">
        <div className={styles.state}>Loading…</div>
      </AppLayout>
    )
  }

  const { metrics, trends, latestWorkout } = overview

  return (
    <AppLayout title="Overview" subtitle={formatHeaderDate(overview.date)}>
      <CardGrid>
        <MetricWidget
          domain="energy"
          accentVar="--qv-domain-energy"
          label="Active energy"
          value={metrics.activeEnergyKcal != null ? Math.round(metrics.activeEnergyKcal) : '—'}
          unit="kcal"
          sparklineValues={seriesValues(trends.activeEnergyKcal)}
        />
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Resting heart rate"
          value={metrics.restingHeartBpm ?? '—'}
          unit="bpm"
          trend={weeklyTrend(trends.restingHeartBpm, (delta) => `${delta > 0 ? '+' : ''}${Math.round(delta)} bpm`)}
          sparklineValues={seriesValues(trends.restingHeartBpm)}
        />
        <MetricWidget
          domain="activity"
          accentVar="--qv-domain-activity"
          label="Steps"
          value={metrics.steps != null ? metrics.steps.toLocaleString() : '—'}
          sparklineValues={seriesValues(trends.steps)}
        />
        <MetricWidget
          domain="sleep"
          accentVar="--qv-domain-sleep"
          label="Sleep"
          value={formatSleep(metrics.sleepMinutes)}
          sparklineValues={seriesValues(trends.sleepMinutes)}
        />
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Heart rate variability"
          value={metrics.hrvMs ?? '—'}
          unit="ms"
        />
        <MetricWidget
          domain="recovery"
          accentVar="--qv-domain-recovery"
          label="Cardio fitness"
          value={metrics.vo2Max ?? '—'}
          unit={metrics.vo2Max != null ? 'ml/kg/min' : undefined}
          secondary={metrics.vo2Max == null ? 'Not available from synced data yet' : undefined}
        />
        <MetricWidget
          domain="body"
          accentVar="--qv-domain-body"
          label="Body weight"
          value={metrics.bodyMassKg ?? '—'}
          unit={metrics.bodyMassKg != null ? 'kg' : undefined}
        />
        <MetricWidget
          domain="recovery"
          accentVar="--qv-domain-recovery"
          label="Recovery"
          value={metrics.recoveryScore ?? '—'}
          unit={metrics.recoveryScore != null ? '/ 100' : undefined}
        />
      </CardGrid>

      <LineChartCard
        title="Resting heart rate"
        subtitle="Last 30 days"
        series={[{ label: 'Resting heart rate', color: 'var(--qv-domain-heart)', points: trends.restingHeartBpm }]}
      />

      <WorkoutSummaryCard workout={latestWorkout} />
    </AppLayout>
  )
}
