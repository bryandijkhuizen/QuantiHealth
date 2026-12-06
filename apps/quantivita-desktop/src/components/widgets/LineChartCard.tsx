import type { TrendPoint } from '../../lib/types'
import { buildLinePath } from '../../lib/chart'
import { Card } from './Card'
import styles from './LineChartCard.module.css'

export type ChartSeries = {
  label: string
  color: string
  points: TrendPoint[]
}

type LineChartCardProps = {
  title: string
  subtitle?: string
  series: ChartSeries[]
  height?: number
}

const WIDTH = 640
const PADDING = 8

function formatAxisDate(date: string) {
  const parsed = new Date(`${date}T00:00:00`)
  if (Number.isNaN(parsed.getTime())) return date
  return parsed.toLocaleDateString(undefined, { month: 'short', day: 'numeric' })
}

export function LineChartCard({ title, subtitle, series, height = 180 }: LineChartCardProps) {
  const longestSeries = series.reduce((longest, current) => (current.points.length > longest.length ? current.points : longest), [] as TrendPoint[])
  const hasData = series.some((item) => item.points.filter((point) => point.value != null).length >= 2)

  const gridLines = [0, 0.25, 0.5, 0.75, 1]
  const tickCount = Math.min(5, longestSeries.length)
  const tickDates =
    tickCount > 1
      ? Array.from({ length: tickCount }, (_, index) => {
          const position = Math.round((index / (tickCount - 1)) * (longestSeries.length - 1))
          return longestSeries[position]?.date
        })
      : []

  return (
    <Card>
      <div className={styles.titleRow}>
        <span className={styles.title}>{title}</span>
        {subtitle ? <span className={styles.subtitle}>{subtitle}</span> : null}
      </div>
      {series.length > 1 ? (
        <div className={styles.legend}>
          {series.map((item) => (
            <span key={item.label} className={styles.legendItem}>
              <span className={styles.legendDot} style={{ background: item.color }} />
              {item.label}
            </span>
          ))}
        </div>
      ) : null}
      {hasData ? (
        <div className={styles.chartWrap}>
          <svg width="100%" height={height} viewBox={`0 0 ${WIDTH} ${height}`} preserveAspectRatio="none">
            {gridLines.map((fraction) => {
              const y = PADDING + fraction * (height - PADDING * 2 - 18)
              return <line key={fraction} x1={0} y1={y} x2={WIDTH} y2={y} className={styles.gridline} />
            })}
            {series.map((item) => {
              const built = buildLinePath(
                item.points.map((point) => point.value),
                WIDTH,
                height - 18,
                PADDING,
              )
              if (!built) return null
              return <path key={item.label} d={built.path} fill="none" stroke={item.color} strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" />
            })}
            {tickDates.map((date, index) => {
              if (!date) return null
              const x =
                tickCount > 1 ? PADDING + (index / (tickCount - 1)) * (WIDTH - PADDING * 2) : WIDTH / 2
              const anchor = index === 0 ? 'start' : index === tickCount - 1 ? 'end' : 'middle'
              return (
                <text key={date} x={x} y={height - 4} textAnchor={anchor} className={styles.axisLabel}>
                  {formatAxisDate(date)}
                </text>
              )
            })}
          </svg>
        </div>
      ) : (
        <div className={styles.empty}>Not enough synced data yet for this period.</div>
      )}
    </Card>
  )
}
