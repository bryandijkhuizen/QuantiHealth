import { useId, useState } from 'react'
import { IconEmptyBox } from './icons'

// Lightweight, dependency-free SVG chart primitives shared by the Charts and
// Widgets galleries. All charts share consistent padding, gridlines, axis
// labels and a hover tooltip, and never render a missing value as zero —
// gaps in a series simply break the line/area rather than dropping to 0.

const W = 560
const H = 220
const PAD = { top: 16, right: 16, bottom: 28, left: 40 }

function scale(domain: [number, number], range: [number, number]) {
  const [d0, d1] = domain
  const [r0, r1] = range
  const span = d1 - d0 || 1
  return (v: number) => r0 + ((v - d0) / span) * (r1 - r0)
}

function niceStep(roughStep: number) {
  const magnitude = Math.pow(10, Math.floor(Math.log10(roughStep)))
  const residual = roughStep / magnitude
  const niceResidual = residual >= 5 ? 10 : residual >= 2 ? 5 : residual >= 1 ? 2 : 1
  return niceResidual * magnitude
}

function niceTicks(min: number, max: number, count = 4) {
  if (min === max) return [min]
  const step = niceStep((max - min) / count)
  const niceMin = Math.floor(min / step) * step
  const niceMax = Math.ceil(max / step) * step
  const ticks: number[] = []
  for (let v = niceMin; v <= niceMax + step * 0.5; v += step) ticks.push(Math.round(v * 100) / 100)
  return ticks
}

export function ChartEmptyState({ label = 'No data for this range' }: { label?: string }) {
  return (
    <div className="qv-empty-state" style={{ height: H, justifyContent: 'center' }}>
      <IconEmptyBox />
      <div className="qv-empty-state-title">{label}</div>
    </div>
  )
}

function ChartFrame({
  children,
  legend,
  yLabels,
  xLabels,
}: {
  children: React.ReactNode
  legend?: { label: string; color: string }[]
  yLabels?: { y: number; label: string }[]
  xLabels?: { x: number; label: string }[]
}) {
  return (
    <div>
      <svg viewBox={`0 0 ${W} ${H}`} width="100%" height={H} role="img">
        {/* gridlines */}
        {yLabels?.map((t) => (
          <line key={t.y} x1={PAD.left} x2={W - PAD.right} y1={t.y} y2={t.y} stroke="var(--qv-border)" strokeWidth={1} />
        ))}
        {yLabels?.map((t) => (
          <text key={`l-${t.y}`} x={PAD.left - 8} y={t.y + 3} fontSize={10} textAnchor="end" fill="var(--qv-text-tertiary)">
            {t.label}
          </text>
        ))}
        {xLabels?.map((t) => (
          <text key={t.x} x={t.x} y={H - 8} fontSize={10} textAnchor="middle" fill="var(--qv-text-tertiary)">
            {t.label}
          </text>
        ))}
        {children}
      </svg>
      {legend && (
        <div className="sg-row" style={{ gap: 14, marginTop: 6 }}>
          {legend.map((l) => (
            <span key={l.label} style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontSize: 12, color: 'var(--qv-text-secondary)' }}>
              <span style={{ width: 8, height: 8, borderRadius: 4, background: l.color, display: 'inline-block' }} />
              {l.label}
            </span>
          ))}
        </div>
      )}
    </div>
  )
}

export type SeriesPoint = { x: number; y: number | null }

function buildPath(points: SeriesPoint[], xScale: (v: number) => number, yScale: (v: number) => number) {
  const segments: string[] = []
  let current: string[] = []
  points.forEach((p, i) => {
    if (p.y === null) {
      if (current.length) segments.push(current.join(' '))
      current = []
      return
    }
    const cmd = `${current.length ? 'L' : 'M'}${xScale(p.x)},${yScale(p.y)}`
    current.push(cmd)
    if (i === points.length - 1 && current.length) segments.push(current.join(' '))
  })
  return segments
}

interface LineChartProps {
  points: SeriesPoint[]
  color?: string
  variant?: 'line' | 'area' | 'elevation'
  secondary?: { points: SeriesPoint[]; color: string }
  band?: { low: number; high: number }[]
  unit?: string
  xTickLabels?: string[]
}

export function LineChart({ points, color = 'var(--qv-accent)', variant = 'line', secondary, band, unit = '', xTickLabels }: LineChartProps) {
  const [hover, setHover] = useState<number | null>(null)
  const id = useId()
  const known = points.filter((p) => p.y !== null) as { x: number; y: number }[]
  if (known.length === 0) return <ChartEmptyState />

  const xs = points.map((p) => p.x)
  const ys = known.map((p) => p.y)
  const secondaryKnown = secondary?.points.filter((p) => p.y !== null) as { x: number; y: number }[] | undefined

  const xScale = scale([Math.min(...xs), Math.max(...xs)], [PAD.left, W - PAD.right])
  const rawMin = Math.min(...ys, ...(band?.map((b) => b.low) ?? []))
  const rawMax = Math.max(...ys, ...(band?.map((b) => b.high) ?? []))
  const ticks = niceTicks(rawMin, rawMax)
  const yMin = ticks[0]
  const yMax = ticks[ticks.length - 1]
  const yScale = scale([yMin, yMax], [H - PAD.bottom, PAD.top])
  const ySecScale = secondaryKnown
    ? scale([Math.min(...secondaryKnown.map((p) => p.y)), Math.max(...secondaryKnown.map((p) => p.y)) * 1.05], [H - PAD.bottom, PAD.top])
    : undefined

  const yLabels = ticks.map((t) => ({ y: yScale(t), label: `${t}${unit}` }))
  const xLabels = xTickLabels
    ? xTickLabels.map((label, i) => ({ x: xScale(i), label })).filter((_, i) => i % Math.ceil(xTickLabels.length / 6) === 0)
    : undefined

  const linePaths = buildPath(points, xScale, yScale)
  const areaPaths =
    variant !== 'line'
      ? (() => {
          const segs: { x: number; y: number }[][] = []
          let run: { x: number; y: number }[] = []
          points.forEach((p, i) => {
            if (p.y === null) {
              if (run.length > 1) segs.push(run)
              run = []
              return
            }
            run.push({ x: p.x, y: p.y })
            if (i === points.length - 1 && run.length > 1) segs.push(run)
          })
          return segs.map((s) => {
            const top = s.map((p, i) => `${i ? 'L' : 'M'}${xScale(p.x)},${yScale(p.y)}`).join(' ')
            const base = yScale(yMin)
            return `${top} L${xScale(s[s.length - 1].x)},${base} L${xScale(s[0].x)},${base} Z`
          })
        })()
      : []

  const secondaryPaths = secondary && ySecScale ? buildPath(secondary.points, xScale, ySecScale) : []

  return (
    <ChartFrame
      yLabels={yLabels}
      xLabels={xLabels}
      legend={secondary ? [{ label: 'Primary', color }, { label: 'Secondary', color: secondary.color }] : undefined}
    >
      <defs>
        <linearGradient id={`${id}-fill`} x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" stopColor={color} stopOpacity={variant === 'elevation' ? 0.35 : 0.22} />
          <stop offset="100%" stopColor={color} stopOpacity={0} />
        </linearGradient>
      </defs>
      {band && (
        <path
          d={`${band.map((b, i) => `${i ? 'L' : 'M'}${xScale(i)},${yScale(b.high)}`).join(' ')} ${band
            .slice()
            .reverse()
            .map((b, i) => `L${xScale(band.length - 1 - i)},${yScale(b.low)}`)
            .join(' ')} Z`}
          fill={color}
          opacity={0.14}
        />
      )}
      {areaPaths.map((d, i) => <path key={i} d={d} fill={`url(#${id}-fill)`} stroke="none" />)}
      {linePaths.map((d, i) => (
        <path key={i} d={d} fill="none" stroke={color} strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" />
      ))}
      {secondaryPaths.map((d, i) => (
        <path key={`s${i}`} d={d} fill="none" stroke={secondary!.color} strokeWidth={2} strokeDasharray="4 3" strokeLinecap="round" />
      ))}
      {known.map((p) => (
        <circle
          key={p.x}
          cx={xScale(p.x)}
          cy={yScale(p.y)}
          r={hover === p.x ? 4 : 0}
          fill={color}
          onMouseEnter={() => setHover(p.x)}
          onMouseLeave={() => setHover(null)}
        />
      ))}
      {known.map((p) => (
        <rect
          key={`hit-${p.x}`}
          x={xScale(p.x) - 8}
          y={PAD.top}
          width={16}
          height={H - PAD.top - PAD.bottom}
          fill="transparent"
          onMouseEnter={() => setHover(p.x)}
          onMouseLeave={() => setHover(null)}
        />
      ))}
      {hover !== null &&
        (() => {
          const p = known.find((k) => k.x === hover)
          if (!p) return null
          return (
            <g>
              <line x1={xScale(p.x)} x2={xScale(p.x)} y1={PAD.top} y2={H - PAD.bottom} stroke={color} strokeOpacity={0.25} />
              <rect x={xScale(p.x) - 26} y={yScale(p.y) - 26} width={52} height={18} rx={5} fill="var(--qv-text)" />
              <text x={xScale(p.x)} y={yScale(p.y) - 13} fontSize={10} fill="var(--qv-bg)" textAnchor="middle">
                {p.y}
                {unit}
              </text>
            </g>
          )
        })()}
    </ChartFrame>
  )
}

export function BarChart({
  data,
  color = 'var(--qv-accent)',
  stackedColors,
  gap = 6,
}: {
  data: { label: string; value: number | null; stack?: number[] }[]
  color?: string
  stackedColors?: string[]
  gap?: number
}) {
  const nonNull = data.filter((d) => d.value !== null)
  if (nonNull.length === 0) return <ChartEmptyState />
  const rawMax = Math.max(...nonNull.map((d) => (d.stack ? d.stack.reduce((a, b) => a + b, 0) : d.value ?? 0)))
  const ticks = niceTicks(0, rawMax)
  const max = ticks[ticks.length - 1]
  const yScale = scale([0, max], [H - PAD.bottom, PAD.top])
  const bw = (W - PAD.left - PAD.right) / data.length - gap
  const yLabels = ticks.map((t) => ({ y: yScale(t), label: `${t}` }))

  return (
    <ChartFrame yLabels={yLabels}>
      {data.map((d, i) => {
        const x = PAD.left + i * ((W - PAD.left - PAD.right) / data.length) + gap / 2
        if (d.value === null) return null
        if (d.stack) {
          let acc = 0
          return (
            <g key={d.label}>
              {d.stack.map((v, si) => {
                const y0 = yScale(acc)
                acc += v
                const y1 = yScale(acc)
                return <rect key={si} x={x} y={y1} width={bw} height={y0 - y1} fill={stackedColors?.[si] ?? color} rx={2} />
              })}
            </g>
          )
        }
        const y = yScale(d.value)
        return <rect key={d.label} x={x} y={y} width={bw} height={H - PAD.bottom - y} fill={color} rx={3} />
      })}
      {data.map((d, i) => {
        const x = PAD.left + i * ((W - PAD.left - PAD.right) / data.length) + (W - PAD.left - PAD.right) / data.length / 2
        return (
          <text key={`xl-${d.label}`} x={x} y={H - 8} fontSize={10} textAnchor="middle" fill="var(--qv-text-tertiary)">
            {d.label}
          </text>
        )
      })}
    </ChartFrame>
  )
}

export function Histogram({ buckets, color = 'var(--qv-accent)' }: { buckets: { label: string; count: number }[]; color?: string }) {
  return <BarChart data={buckets.map((b) => ({ label: b.label, value: b.count }))} color={color} gap={1} />
}

export function ScatterChart({ points, color = 'var(--qv-accent)' }: { points: { x: number; y: number; label?: string }[]; color?: string }) {
  if (points.length === 0) return <ChartEmptyState />
  const xs = points.map((p) => p.x)
  const ys = points.map((p) => p.y)
  const xScale = scale([Math.min(...xs) * 0.95, Math.max(...xs) * 1.05], [PAD.left, W - PAD.right])
  const yScale = scale([Math.min(...ys) * 0.95, Math.max(...ys) * 1.05], [H - PAD.bottom, PAD.top])
  const yLabels = niceTicks(Math.min(...ys), Math.max(...ys)).map((t) => ({ y: yScale(t), label: `${t}` }))
  return (
    <ChartFrame yLabels={yLabels}>
      {points.map((p, i) => (
        <circle key={i} cx={xScale(p.x)} cy={yScale(p.y)} r={4} fill={color} opacity={0.75}>
          {p.label && <title>{p.label}</title>}
        </circle>
      ))}
    </ChartFrame>
  )
}

export function DonutChart({ segments, size = 160 }: { segments: { label: string; value: number; color: string }[]; size?: number }) {
  const total = segments.reduce((a, b) => a + b.value, 0)
  if (total === 0) return <ChartEmptyState label="No data" />
  const r = size / 2 - 10
  const cx = size / 2
  const cy = size / 2
  let angle = -90
  const arcs = segments.map((s) => {
    const sweep = (s.value / total) * 360
    const start = angle
    const end = angle + sweep
    angle = end
    const large = sweep > 180 ? 1 : 0
    const toXY = (deg: number) => {
      const rad = (deg * Math.PI) / 180
      return [cx + r * Math.cos(rad), cy + r * Math.sin(rad)]
    }
    const [x1, y1] = toXY(start)
    const [x2, y2] = toXY(end)
    return { d: `M${cx},${cy} L${x1},${y1} A${r},${r} 0 ${large} 1 ${x2},${y2} Z`, color: s.color, label: s.label, value: s.value }
  })
  return (
    <div className="sg-row" style={{ alignItems: 'center' }}>
      <svg viewBox={`0 0 ${size} ${size}`} width={size} height={size}>
        {arcs.map((a) => (
          <path key={a.label} d={a.d} fill={a.color}>
            <title>{`${a.label}: ${a.value}`}</title>
          </path>
        ))}
        <circle cx={cx} cy={cy} r={r * 0.58} fill="var(--qv-surface)" />
      </svg>
      <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
        {segments.map((s) => (
          <span key={s.label} style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 12, color: 'var(--qv-text-secondary)' }}>
            <span style={{ width: 8, height: 8, borderRadius: 4, background: s.color, display: 'inline-block' }} />
            {s.label} · {s.value}
          </span>
        ))}
      </div>
    </div>
  )
}

export function CalendarHeatmap({ cells, color = 'var(--qv-accent)', weeks = 12 }: { cells: { day: number; value: number }[]; color?: string; weeks?: number }) {
  const max = Math.max(...cells.map((c) => c.value), 1)
  const cell = 13
  const gap = 3
  return (
    <svg viewBox={`0 0 ${weeks * (cell + gap)} ${7 * (cell + gap)}`} width="100%" height={7 * (cell + gap)}>
      {cells.map((c) => {
        const week = Math.floor(c.day / 7)
        const dow = c.day % 7
        const opacity = c.value === 0 ? 0.08 : 0.25 + (c.value / max) * 0.75
        return (
          <rect
            key={c.day}
            x={week * (cell + gap)}
            y={dow * (cell + gap)}
            width={cell}
            height={cell}
            rx={3}
            fill={color}
            opacity={opacity}
          >
            <title>{`Day ${c.day}: ${c.value}`}</title>
          </rect>
        )
      })}
    </svg>
  )
}

export function HRZoneBar({ zones }: { zones: { zone: string; minutes: number; color: string }[] }) {
  const total = zones.reduce((a, b) => a + b.minutes, 0)
  return (
    <div>
      <div style={{ display: 'flex', height: 28, borderRadius: 8, overflow: 'hidden' }}>
        {zones.map((z) => (
          <div key={z.zone} style={{ width: `${(z.minutes / total) * 100}%`, background: z.color }} title={`${z.zone}: ${z.minutes} min`} />
        ))}
      </div>
      <div className="sg-row" style={{ marginTop: 8, gap: 14 }}>
        {zones.map((z) => (
          <span key={z.zone} style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 12, color: 'var(--qv-text-secondary)' }}>
            <span style={{ width: 8, height: 8, borderRadius: 4, background: z.color, display: 'inline-block' }} />
            {z.zone} · {z.minutes}m
          </span>
        ))}
      </div>
    </div>
  )
}

export function SleepTimeline({ stages, totalMinutes }: { stages: { stage: string; start: number; end: number; color: string }[]; totalMinutes: number }) {
  return (
    <div>
      <div style={{ position: 'relative', height: 32, borderRadius: 8, background: 'var(--qv-sidebar-active-bg)', overflow: 'hidden' }}>
        {stages.map((s, i) => (
          <div
            key={i}
            style={{
              position: 'absolute',
              left: `${(s.start / totalMinutes) * 100}%`,
              width: `${((s.end - s.start) / totalMinutes) * 100}%`,
              top: 0,
              bottom: 0,
              background: s.color,
            }}
            title={`${s.stage}: ${s.end - s.start} min`}
          />
        ))}
      </div>
      <div className="sg-row" style={{ marginTop: 8, gap: 14 }}>
        {['Awake', 'REM', 'Core', 'Deep'].map((label) => (
          <span key={label} style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 12, color: 'var(--qv-text-secondary)' }}>
            <span
              style={{ width: 8, height: 8, borderRadius: 4, background: stages.find((s) => s.stage === label)?.color, display: 'inline-block' }}
            />
            {label}
          </span>
        ))}
      </div>
    </div>
  )
}

export function MiniSparkline({ values, color = 'var(--qv-accent)', width = 72, height = 28 }: { values: number[]; color?: string; width?: number; height?: number }) {
  if (values.length === 0) return null
  const min = Math.min(...values)
  const max = Math.max(...values)
  const xScale = scale([0, values.length - 1], [2, width - 2])
  const yScale = scale([min, max], [height - 2, 2])
  const d = values.map((v, i) => `${i ? 'L' : 'M'}${xScale(i)},${yScale(v)}`).join(' ')
  return (
    <svg viewBox={`0 0 ${width} ${height}`} width={width} height={height}>
      <path d={d} fill="none" stroke={color} strokeWidth={1.6} strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  )
}
