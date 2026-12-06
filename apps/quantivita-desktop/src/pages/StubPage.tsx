import type { CSSProperties } from 'react'
import { AppLayout } from '../components/layout/AppLayout'
import { DomainIcon } from '../components/Icon'
import type { DomainId } from '../lib/domains'
import styles from './StubPage.module.css'

type StubPageProps = {
  domain: DomainId
  title: string
  accentVar: string | null
}

export function StubPage({ domain, title, accentVar }: StubPageProps) {
  const style = accentVar ? ({ '--qv-accent-color': `var(${accentVar})` } as CSSProperties) : undefined

  return (
    <AppLayout title={title}>
      <div className={styles.card} style={style}>
        <DomainIcon id={domain} size={28} className={styles.icon} />
        <p className={styles.text}>
          {title} analytics land in a later phase of the Quantivita Desktop roadmap. Phase 1 establishes the
          navigation, design system and widget primitives this page will be built from.
        </p>
      </div>
    </AppLayout>
  )
}
