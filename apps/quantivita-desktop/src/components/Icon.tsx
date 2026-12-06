import type { DomainId } from '../lib/domains'

type IconProps = {
  size?: number
  className?: string
}

const SHARED_PROPS = {
  viewBox: '0 0 24 24',
  fill: 'none',
  stroke: 'currentColor',
  strokeWidth: 1.6,
  strokeLinecap: 'round' as const,
  strokeLinejoin: 'round' as const,
}

const PATHS: Record<DomainId | 'settings', string[]> = {
  overview: ['M4 4h7v7H4z', 'M13 4h7v4h-7z', 'M13 10h7v10h-7z', 'M4 13h7v7H4z'],
  activity: ['M3 12h4l2 7 4-14 2 7h6'],
  workouts: ['M6.5 7 4 9.5v5L6.5 17', 'M17.5 7 20 9.5v5L17.5 17', 'M8 12h8', 'M8 9v6', 'M16 9v6'],
  heart: ['M12 20s-7-4.4-9.5-9A5.5 5.5 0 0 1 12 6.5 5.5 5.5 0 0 1 21.5 11c-2.5 4.6-9.5 9-9.5 9Z'],
  energy: ['M13 2 4 14h6l-1 8 9-12h-6z'],
  sleep: ['M20 13.5A8.5 8.5 0 1 1 10.5 4 7 7 0 0 0 20 13.5Z'],
  recovery: ['M3 12h4l2-6 4 12 2-6h6'],
  body: ['M12 3a2.5 2.5 0 1 1 0 5 2.5 2.5 0 0 1 0-5Z', 'M7 21l2-8-2-4 4-2 1 2h0l1-2 4 2-2 4 2 8', 'M9 13h6'],
  nutrition: ['M7 3v6a2 2 0 0 0 2 2v10', 'M7 3v6', 'M10 3v8', 'M16 3c-2 0-3 2-3 5s1 5 3 5v8'],
  'data-explorer': ['M4 19V5', 'M4 19h16', 'M8 15l3-4 3 2 4-6'],
  settings: [
    'M12 15.5a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7Z',
    'M19.4 13.5a1.7 1.7 0 0 0 .3 1.9l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.9-.3 1.7 1.7 0 0 0-1 1.5V19a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1-1.6 1.7 1.7 0 0 0-1.9.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.9 1.7 1.7 0 0 0-1.5-1H4a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.6-1 1.7 1.7 0 0 0-.3-1.9l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.9.3H10a1.7 1.7 0 0 0 1-1.5V4a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.9-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.9V10c.2.6.7 1 1.5 1H20a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1Z',
  ],
}

export function DomainIcon({ id, size = 18, className }: { id: DomainId | 'settings' } & IconProps) {
  const paths = PATHS[id]
  return (
    <svg width={size} height={size} className={className} {...SHARED_PROPS}>
      {paths.map((d) => (
        <path key={d} d={d} />
      ))}
    </svg>
  )
}

export function ChevronRightIcon({ size = 16, className }: IconProps) {
  return (
    <svg width={size} height={size} className={className} {...SHARED_PROPS}>
      <path d="m9 6 6 6-6 6" />
    </svg>
  )
}

export function TrendUpIcon({ size = 14, className }: IconProps) {
  return (
    <svg width={size} height={size} className={className} {...SHARED_PROPS}>
      <path d="M4 16 10 10l4 4 6-7" />
      <path d="M15 7h5v5" />
    </svg>
  )
}

export function TrendDownIcon({ size = 14, className }: IconProps) {
  return (
    <svg width={size} height={size} className={className} {...SHARED_PROPS}>
      <path d="M4 8 10 14l4-4 6 7" />
      <path d="M15 17h5v-5" />
    </svg>
  )
}
