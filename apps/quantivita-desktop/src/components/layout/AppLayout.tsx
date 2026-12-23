import type { ReactNode } from 'react'
import { WhatsNewOnUpdate } from '../WhatsNewDialog'
import { Sidebar } from './Sidebar'
import styles from './AppLayout.module.css'

type AppLayoutProps = {
  title: string
  subtitle?: string
  children: ReactNode
}

export function AppLayout({ title, subtitle, children }: AppLayoutProps) {
  return (
    <div className={styles.shell}>
      <Sidebar />
      <main className={styles.content}>
        <div className={styles.contentInner}>
          <div className={styles.pageHeader}>
            <h1 className={styles.pageTitle}>{title}</h1>
            {subtitle ? <p className={styles.pageSubtitle}>{subtitle}</p> : null}
          </div>
          {children}
        </div>
      </main>
      <WhatsNewOnUpdate />
    </div>
  )
}
