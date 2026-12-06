import styles from './UnavailableNote.module.css'

type UnavailableNoteProps = {
  title?: string
  items: string[]
}

/**
 * Flags vision-doc metrics/visualizations this domain page cannot show yet
 * because the iOS app doesn't sync that HealthKit data (or because the
 * backend data model has no field for it), instead of inventing fake data.
 */
export function UnavailableNote({ title = 'Not yet synced', items }: UnavailableNoteProps) {
  if (items.length === 0) return null
  return (
    <div className={styles.note}>
      <span className={styles.title}>{title}</span>
      <ul className={styles.list}>
        {items.map((item) => (
          <li key={item}>{item}</li>
        ))}
      </ul>
    </div>
  )
}
