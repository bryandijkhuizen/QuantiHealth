export type ChartPoint = {
  x: number
  y: number
}

/**
 * Maps a series of possibly-null numeric values onto an SVG path, scaled to
 * fill the given width/height. Returns null when there are fewer than two
 * usable points (not enough to draw a line).
 */
export function buildLinePath(
  values: Array<number | null>,
  width: number,
  height: number,
  padding = 2,
): { path: string; points: ChartPoint[]; min: number; max: number } | null {
  const usable = values.map((value, index) => ({ value, index })).filter((entry) => entry.value != null) as Array<{
    value: number
    index: number
  }>
  if (usable.length < 2) return null

  const min = Math.min(...usable.map((entry) => entry.value))
  const max = Math.max(...usable.map((entry) => entry.value))
  const range = max - min || 1
  const innerWidth = width - padding * 2
  const innerHeight = height - padding * 2
  const lastIndex = values.length - 1

  const points: ChartPoint[] = usable.map((entry) => ({
    x: padding + (entry.index / lastIndex) * innerWidth,
    y: padding + innerHeight - ((entry.value - min) / range) * innerHeight,
  }))

  const path = points.map((point, index) => `${index === 0 ? 'M' : 'L'}${point.x.toFixed(2)},${point.y.toFixed(2)}`).join(' ')

  return { path, points, min, max }
}
