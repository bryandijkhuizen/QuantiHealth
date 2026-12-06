import { buildLinePath } from '../../lib/chart'

type SparklineProps = {
  values: Array<number | null>
  color: string
  width?: number
  height?: number
}

export function Sparkline({ values, color, width = 96, height = 32 }: SparklineProps) {
  const built = buildLinePath(values, width, height, 2)
  if (!built) return null

  return (
    <svg width={width} height={height} viewBox={`0 0 ${width} ${height}`} aria-hidden="true">
      <path d={built.path} fill="none" stroke={color} strokeWidth={1.75} strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  )
}
