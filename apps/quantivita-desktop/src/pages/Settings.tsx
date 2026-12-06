import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { AppLayout } from '../components/layout/AppLayout'
import { getSession, logout } from '../lib/api'
import styles from './Settings.module.css'

export function SettingsPage() {
  const [accountId, setAccountId] = useState<string | null>(null)
  const navigate = useNavigate()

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
    </AppLayout>
  )
}
