import { IconBike, IconGeneric, IconRun, IconStrength, IconSwim, IconWalk } from './icons'
import { WorkoutSummaryCard } from './widgets'
import { domainTokens, morningRunShare } from '../data/sampleData'

const workoutTypes = [
  { key: 'running', title: 'Morning Run', icon: IconRun, distance: '8.2 km', duration: '41:12', pace: '5:01 /km', color: domainTokens.workouts },
  { key: 'cycling', title: 'Hill Repeats', icon: IconBike, distance: '34.6 km', duration: '1:12:40', pace: '28.6 km/h', color: domainTokens.activity },
  { key: 'walking', title: 'Evening Walk', icon: IconWalk, distance: '3.4 km', duration: '36:00', pace: '10:35 /km', color: domainTokens.energy },
  { key: 'strength', title: 'Upper Body', icon: IconStrength, distance: '6 exercises', duration: '52:03', pace: '318 kcal', color: domainTokens.body },
  { key: 'swimming', title: 'Pool Session', icon: IconSwim, distance: '1.8 km', duration: '38:20', pace: '2:08 /100m', color: domainTokens.recovery },
  { key: 'generic', title: 'Yoga', icon: IconGeneric, distance: '—', duration: '30:00', pace: '142 kcal', color: domainTokens.sleep },
] as const

export function WorkoutCardGallery() {
  return (
    <div className="sg-grid cols-2">
      {workoutTypes.map((w) => (
        <WorkoutSummaryCard
          key={w.key}
          title={w.title}
          dateLabel={`Dec 6, 2026 · ${w.key === 'running' ? '6:45 AM' : '7:30 PM'}`}
          distance={w.distance}
          duration={w.duration}
          pace={w.pace}
          icon={<w.icon width={18} height={18} />}
          color={w.color}
        />
      ))}
    </div>
  )
}

export function ShareCard({ theme = 'dark', variant = 'expanded' }: { theme?: 'dark' | 'light'; variant?: 'compact' | 'expanded' }) {
  const s = morningRunShare
  return (
    <div className={`qv-share-card${theme === 'light' ? ' light' : ''}`} style={{ width: variant === 'compact' ? 260 : 320 }}>
      <div className="qv-share-meta">
        {s.dateLabel} · {s.device}
      </div>
      {variant === 'expanded' && <div className="qv-share-title">{s.title}</div>}
      <div className="qv-share-stats" style={{ marginTop: variant === 'compact' ? 10 : 0 }}>
        <div>
          <div className="qv-share-stat-label">Distance</div>
          <div className="qv-share-stat-value qv-numeral">{s.distance}</div>
        </div>
        <div>
          <div className="qv-share-stat-label">Duration</div>
          <div className="qv-share-stat-value qv-numeral">{s.duration}</div>
        </div>
        <div>
          <div className="qv-share-stat-label">Pace</div>
          <div className="qv-share-stat-value qv-numeral">{s.pace}</div>
        </div>
      </div>
    </div>
  )
}
