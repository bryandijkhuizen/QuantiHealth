import type { CSSProperties } from 'react'
import type { DomainId } from '../../lib/domains'
import { DomainIcon, TrendDownIcon, TrendUpIcon } from '../Icon'
import { Card } from './Card'
import { Sparkline } from './Sparkline'
import styles from './MetricWidget.module.css'

type Trend = {
  label: string
  direction: 'up' | 'down' | 'flat'
}

type MetricWidgetProps = {
  domain?: DomainId | 'settings'
  label: string
  value: string | number
  unit?: string
  accentVar?: string
  trend?: Trend
  sparklineValues?: Array<number | null>
  secondary?: string
  onClick?: () => void
}

const TREND_CLASS: Record<Trend['direction'], string> = {
  up: styles.trendUp,
  down: styles.trendDown,
  flat: styles.trendFlat,
}

/**
 * The "single metric" / "metric with trend indicator" / "sparkline" widget
 * types from docs/quantivita-desktop-vision.md section 15 are the same
 * anatomy with optional parts, so they share this one component.
 */
export function MetricWidget({
  domain,
  label,
  value,
  unit,
  accentVar,
  trend,
  sparklineValues,
  secondary,
  onClick,
}: MetricWidgetProps) {
  const style = accentVar ? ({ '--qv-accent-color': `var(${accentVar})` } as CSSProperties) : undefined

  return (
    <Card onClick={onClick}>
      <div className={styles.header} style={style}>
        {domain ? <DomainIcon id={domain} size={16} className={styles.icon} /> : null}
        <span className={styles.label}>{label}</span>
      </div>
      <div className={styles.valueRow}>
        <span className={`${styles.value} qv-numeral`}>{value}</span>
        {unit ? <span className={styles.unit}>{unit}</span> : null}
      </div>
      {trend || sparklineValues || secondary ? (
        <div className={styles.footer}>
          {trend ? (
            <span className={`${styles.trend} ${TREND_CLASS[trend.direction]}`}>
              {trend.direction === 'up' ? <TrendUpIcon /> : trend.direction === 'down' ? <TrendDownIcon /> : null}
              {trend.label}
            </span>
          ) : secondary ? (
            <span className={styles.secondary}>{secondary}</span>
          ) : (
            <span />
          )}
          {sparklineValues ? (
            <Sparkline values={sparklineValues} color={accentVar ? `var(${accentVar})` : 'var(--qv-accent)'} />
          ) : null}
        </div>
      ) : null}
    </Card>
  )
}
