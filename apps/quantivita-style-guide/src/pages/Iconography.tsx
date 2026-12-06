import { PageHeader, Section, useCopy } from '../components/primitives'
import * as Icons from '../components/icons'

const entries = Object.entries(Icons).filter(([name]) => name.startsWith('Icon'))

export default function Iconography() {
  const copy = useCopy()
  return (
    <div>
      <PageHeader
        title="Iconography"
        subtitle="Thin, consistent outline icons — 1.6px stroke, 24×24 grid, rounded joins. Used for navigation, domains and inline UI, never filled."
      />

      <Section title="Icon set" note="Click any icon to copy its import name.">
        <div className="sg-grid" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(96px, 1fr))' }}>
          {entries.map(([name, Icon]) => {
            const Component = Icon as React.ComponentType<{ width?: number; height?: number }>
            return (
              <button
                key={name}
                className="qv-card"
                style={{ display: 'flex', flexDirection: 'column', alignItems: 'center', gap: 8, cursor: 'pointer', border: 'none' }}
                onClick={() => copy(name, name)}
              >
                <Component width={22} height={22} />
                <span style={{ fontSize: 10, color: 'var(--qv-text-secondary)', fontFamily: 'var(--qv-font-mono)' }}>{name.replace('Icon', '')}</span>
              </button>
            )
          })}
        </div>
      </Section>

      <Section title="Stroke weight & sizing" note="Icons scale from 14px (inline metadata) to 24px (sidebar nav) without changing stroke weight proportionally — stroke stays 1.6px at all sizes for consistency.">
        <div className="sg-row" style={{ alignItems: 'center' }}>
          {[14, 16, 18, 20, 24].map((size) => (
            <div key={size} className="qv-card" style={{ textAlign: 'center' }}>
              <Icons.IconHeart width={size} height={size} style={{ color: 'var(--qv-domain-heart, #E36C7A)' }} />
              <div style={{ marginTop: 6, fontSize: 11, color: 'var(--qv-text-secondary)' }}>{size}px</div>
            </div>
          ))}
        </div>
      </Section>
    </div>
  )
}
