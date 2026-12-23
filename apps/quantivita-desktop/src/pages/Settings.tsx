import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { WhatsNewDialog } from '../components/WhatsNewDialog'
import { AppLayout } from '../components/layout/AppLayout'
import { getSession, logout } from '../lib/api'
import { APP_VERSION, releaseFor } from '../lib/whatsNew'
import styles from './Settings.module.css'

export function SettingsPage() {
  const [accountId, setAccountId] = useState<string | null>(null)
  const [showsWhatsNew, setShowsWhatsNew] = useState(false)
  const navigate = useNavigate()
  const release = releaseFor(APP_VERSION)

  useEffect(() => {
    getSession()
      .then((session) => setAccountId(session.accountId))
      .catch(() => setAccountId(null))
  }, [])

  async function handleSignOut() {
    await logout()
    navigate('/sign-in', { replace: true })
  }

  return (
    <AppLayout title="Settings">
      <div className={styles.card}>
        <div className={styles.row}>
          <span className={styles.rowLabel}>Signed in as</span>
          <span className={styles.rowValue}>{accountId ?? '—'}</span>
        </div>
        <button className={styles.signOut} type="button" onClick={handleSignOut}>
          Sign out
        </button>
      </div>
      <div className={styles.card}>
        <div className={styles.row}>
          <span className={styles.rowLabel}>Version</span>
          <span className={styles.rowValue}>{APP_VERSION}</span>
        </div>
        {release ? (
          <button className={styles.signOut} type="button" onClick={() => setShowsWhatsNew(true)}>
            What’s new
          </button>
        ) : null}
      </div>
      {release && showsWhatsNew ? <WhatsNewDialog release={release} onClose={() => setShowsWhatsNew(false)} /> : null}
    </AppLayout>
  )
}
