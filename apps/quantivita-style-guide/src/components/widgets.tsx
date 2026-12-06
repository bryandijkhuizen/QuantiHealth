import type { ReactNode } from 'react'
import { MiniSparkline } from './charts'

export type WidgetSize = 'small' | 'medium' | 'large'

interface MetricWidgetProps {
  icon: ReactNode
  label: string
  value: string | number
  unit?: string
  color?: string
  trend?: { direction: 'up' | 'down'; value: string }
  sparkline?: number[]
  size?: WidgetSize
  footer?: string
}

export function MetricWidget({ icon, label, value, unit, color = 'var(--qv-accent)', trend, sparkline, size = 'medium', footer }: MetricWidgetProps) {
  return (
    <div className={`qv-widget size-${size}`} role="button" tabIndex={0}>
      <div className="qv-widget-header" style={{ color }}>
        {icon}
        {label}
      </div>
      <div className="qv-widget-value qv-numeral">
        {value}
        {unit && <span className="qv-widget-unit">{unit}</span>}
      </div>
      {(trend || sparkline) && (
        <div className="sg-row" style={{ justifyContent: 'space-between', alignItems: 'center' }}>
          {trend && (
            <span className={`qv-widget-trend ${trend.direction}`}>
              {trend.direction === 'up' ? '↑' : '↓'} {trend.value}
            </span>
          )}
          {sparkline && <MiniSparkline values={sparkline} color={color} />}
        </div>
      )}
      {footer && <div className="qv-widget-footer">{footer}</div>}
    </div>
  )
}

export function ActivityRings({
  rings = [
    { label: 'Move', value: 0.92, color: 'var(--qv-domain-energy, #E29A4E)' },
    { label: 'Exercise', value: 0.74, color: 'var(--qv-domain-activity, #70AD8B)' },
    { label: 'Stand', value: 1, color: 'var(--qv-domain-recovery, #52AAA5)' },
  ],
  size = 120,
}: {
  rings?: { label: string; value: number; color: string }[]
  size?: number
}) {
  const stroke = size * 0.1
  return (
    <div className="qv-rings">
      <svg viewBox={`0 0 ${size} ${size}`} width={size} height={size}>
        {rings.map((r, i) => {
          const radius = size / 2 - stroke / 2 - i * (stroke + 3)
          const circumference = 2 * Math.PI * radius
          const offset = circumference * (1 - Math.min(1, r.value))
          return (
            <g key={r.label} transform={`rotate(-90 ${size / 2} ${size / 2})`}>
              <circle cx={size / 2} cy={size / 2} r={radius} fill="none" stroke="var(--qv-border)" strokeWidth={stroke} opacity={0.4} />
              <circle
                cx={size / 2}
                cy={size / 2}
                r={radius}
                fill="none"
                stroke={r.color}
                strokeWidth={stroke}
                strokeDasharray={circumference}
                strokeDashoffset={offset}
                strokeLinecap="round"
              />
            </g>
          )
        })}
      </svg>
      <div className="qv-ring-legend">
        {rings.map((r) => (
          <span className="qv-ring-legend-item" key={r.label}>
            <span className="qv-ring-dot" style={{ background: r.color }} />
            {r.label} · {Math.round(r.value * 100)}%
          </span>
        ))}
      </div>
    </div>
  )
}

export function ProgressIndicator({ value, label, color = 'var(--qv-accent)' }: { value: number; label: string; color?: string }) {
  return (
    <div style={{ minWidth: 200 }}>
      <div className="sg-row" style={{ justifyContent: 'space-between', marginBottom: 6 }}>
        <span style={{ fontSize: 13, color: 'var(--qv-text-secondary)' }}>{label}</span>
        <span className="qv-numeral" style={{ fontSize: 13, fontWeight: 600 }}>
          {Math.round(value * 100)}%
        </span>
      </div>
      <div className="qv-progress-track">
        <div className="qv-progress-fill" style={{ width: `${Math.min(100, value * 100)}%`, background: color }} />
      </div>
    </div>
  )
}

export function WorkoutSummaryCard({
  title,
  dateLabel,
  distance,
  duration,
  pace,
  icon,
  color = 'var(--qv-domain-workouts, #608DBB)',
}: {
  title: string
  dateLabel: string
  distance: string
  duration: string
  pace: string
  icon: ReactNode
  color?: string
}) {
  return (
    <div className="qv-workout-card">
      <div className="qv-workout-meta">{dateLabel}</div>
      <div className="qv-workout-title" style={{ color }}>
        {icon} {title}
      </div>
      <div className="qv-workout-stats">
        <div>
          <div className="qv-workout-stat-label">Distance</div>
          <div className="qv-workout-stat-value qv-numeral">{distance}</div>
        </div>
        <div>
          <div className="qv-workout-stat-label">Duration</div>
          <div className="qv-workout-stat-value qv-numeral">{duration}</div>
        </div>
        <div>
          <div className="qv-workout-stat-label">Pace</div>
          <div className="qv-workout-stat-value qv-numeral">{pace}</div>
        </div>
      </div>
    </div>
  )
}

export function MultiMetricSummary({ metrics }: { metrics: { label: string; value: string; color: string }[] }) {
  return (
    <div className="qv-widget size-large" style={{ cursor: 'default' }}>
      <div className="qv-widget-header">Today's summary</div>
      <div className="sg-grid" style={{ gridTemplateColumns: `repeat(${metrics.length}, 1fr)`, gap: 12 }}>
        {metrics.map((m) => (
          <div key={m.label}>
            <div style={{ fontSize: 11, color: 'var(--qv-text-secondary)' }}>{m.label}</div>
            <div className="qv-numeral" style={{ fontSize: 20, fontWeight: 700, color: m.color }}>
              {m.value}
            </div>
          </div>
        ))}
      </div>
    </div>
  )
}
