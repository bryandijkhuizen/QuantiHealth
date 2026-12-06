import { DATE_RANGE_PRESETS, resolveRange } from '../../lib/dateRange'
import type { DateRange, DateRangeId } from '../../lib/types'
import styles from './DateRangeControl.module.css'

type DateRangeControlProps = {
  value: DateRange
  onChange: (range: DateRange) => void
}

/**
 * The "Date selection" global interaction from
 * docs/quantivita-desktop-vision.md section 17. One shared, reusable control
 * for the per-domain date filtering every Phase 2 page needs.
 */
export function DateRangeControl({ value, onChange }: DateRangeControlProps) {
  const bounds = resolveRange(value)

  function handlePresetChange(id: DateRangeId) {
    if (id === 'custom') {
      onChange({ id, from: bounds.from, to: bounds.to })
      return
    }
    onChange({ id, from: null, to: null })
  }

  return (
    <div className={styles.control}>
      <select
        className={styles.select}
        value={value.id}
        onChange={(event) => handlePresetChange(event.target.value as DateRangeId)}
        aria-label="Date range"
      >
        {DATE_RANGE_PRESETS.map((preset) => (
          <option key={preset.id} value={preset.id}>
            {preset.label}
          </option>
        ))}
      </select>
      {value.id === 'custom' ? (
        <div className={styles.customInputs}>
          <input
            type="date"
            className={styles.dateInput}
            value={value.from ?? ''}
            max={value.to ?? undefined}
            onChange={(event) => onChange({ id: 'custom', from: event.target.value || null, to: value.to })}
            aria-label="From date"
          />
          <span className={styles.sep}>–</span>
          <input
            type="date"
            className={styles.dateInput}
            value={value.to ?? ''}
            min={value.from ?? undefined}
            onChange={(event) => onChange({ id: 'custom', from: value.from, to: event.target.value || null })}
            aria-label="To date"
          />
        </div>
      ) : null}
    </div>
  )
}
