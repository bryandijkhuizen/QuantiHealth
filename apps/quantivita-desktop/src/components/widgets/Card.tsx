import type { ReactNode } from 'react'
import styles from './Card.module.css'

type CardProps = {
  children: ReactNode
  onClick?: () => void
  className?: string
}

export function Card({ children, onClick, className }: CardProps) {
  const classes = [styles.card, onClick ? styles.clickable : '', className ?? ''].filter(Boolean).join(' ')
  if (onClick) {
    return (
      <button type="button" className={classes} onClick={onClick}>
        {children}
      </button>
    )
  }
  return <div className={classes}>{children}</div>
}

export function CardGrid({ children }: { children: ReactNode }) {
  return <div className={styles.grid}>{children}</div>
}
