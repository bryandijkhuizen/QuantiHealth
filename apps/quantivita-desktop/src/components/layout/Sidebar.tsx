import type { CSSProperties } from 'react'
import { NavLink } from 'react-router-dom'
import { NAV_ITEMS, SETTINGS_ITEM } from '../../lib/domains'
import { DomainIcon } from '../Icon'
import styles from './Sidebar.module.css'

export function Sidebar() {
  return (
    <nav className={styles.sidebar} aria-label="Primary">
      <div className={styles.wordmark}>Quantivita</div>
      <div className={styles.nav}>
        {NAV_ITEMS.map((item) => (
          <NavLink
            key={item.id}
            to={item.path}
            end={item.path === '/'}
            className={({ isActive }) => (isActive ? `${styles.navLink} ${styles.navLinkActive}` : styles.navLink)}
            style={item.accentVar ? ({ '--qv-accent-color': `var(${item.accentVar})` } as CSSProperties) : undefined}
          >
            <DomainIcon id={item.id} className={styles.icon} />
            <span>{item.label}</span>
          </NavLink>
        ))}
      </div>
      <div className={styles.spacer} />
      <div className={styles.divider} />
      <NavLink
        to={SETTINGS_ITEM.path}
        className={({ isActive }) => (isActive ? `${styles.navLink} ${styles.navLinkActive}` : styles.navLink)}
      >
        <DomainIcon id={SETTINGS_ITEM.id} className={styles.icon} />
        <span>{SETTINGS_ITEM.label}</span>
      </NavLink>
    </nav>
  )
}
