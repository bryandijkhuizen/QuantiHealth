import { PageHeader, Section, Swatch } from '../components/primitives'
import tokens from '../tokens/tokens.json'

const labels: Record<string, string> = {
  bg: 'Background',
  surface: 'Surface',
  surfaceRaised: 'Surface Raised',
  border: 'Border',
  text: 'Text',
  textSecondary: 'Text Secondary',
  textTertiary: 'Text Tertiary',
  accent: 'Accent',
  sidebarBg: 'Sidebar Background',
  sidebarActiveBg: 'Sidebar Active',
  disabledBg: 'Disabled Background',
  disabledText: 'Disabled Text',
  success: 'Success',
  warning: 'Warning',
  error: 'Error',
  info: 'Info',
}

const domainLabels: Record<string, string> = {
  activity: 'Activity',
  workouts: 'Workouts',
  heart: 'Heart',
  energy: 'Energy',
  sleep: 'Sleep',
  recovery: 'Recovery',
  body: 'Body',
  nutrition: 'Nutrition',
}

const structural = new Set(['bg', 'surface', 'surfaceRaised', 'border', 'sidebarBg', 'sidebarActiveBg', 'disabledBg', 'disabledText'])
const textLike = new Set(['text', 'textSecondary', 'accent', 'success', 'warning', 'error', 'info'])

function Scheme({ scheme }: { scheme: 'light' | 'dark' }) {
  const colors = tokens.color[scheme]
  const bg = colors.surface
  return (
    <div className="sg-grid">
      {Object.entries(colors).map(([key, hex]) => (
        <Swatch
          key={key}
          name={labels[key] ?? key}
          hex={hex as string}
          on={bg}
          contrastKind={structural.has(key) ? 'none' : textLike.has(key) ? 'text' : 'large'}
        />
      ))}
    </div>
  )
}

export default function Colors() {
  return (
    <div>
      <PageHeader
        title="Colors"
        subtitle="Domain accent colors plus the full semantic palette, in both light and dark. Click any swatch to copy its hex value."
      />

      <Section
        title="Domain colors"
        note="One consistent accent per health domain, used for metric values, chart series, icons and subtle highlights only — never for app chrome. These are intentionally muted, so they're sized for large text and iconography (3:1), not small body text — see Accessibility."
      >
        <div className="sg-grid">
          {Object.entries(tokens.domain).map(([key, hex]) => (
            <Swatch key={key} name={domainLabels[key] ?? key} hex={hex} on="#ffffff" contrastKind="large" />
          ))}
        </div>
      </Section>

      <Section title="Semantic colors — Light" note="Neutral surfaces, text and feedback colors for light mode.">
        <Scheme scheme="light" />
      </Section>

      <Section title="Semantic colors — Dark" note="The same tokens, dark-mode values.">
        <Scheme scheme="dark" />
      </Section>
    </div>
  )
}
