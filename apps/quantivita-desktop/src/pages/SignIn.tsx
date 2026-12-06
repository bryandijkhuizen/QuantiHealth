import { useEffect, useState } from 'react'
import type { FormEvent } from 'react'
import { useNavigate } from 'react-router-dom'
import { ApiError, appleSignInUrl, getAuthConfig, login } from '../lib/api'
import styles from './SignIn.module.css'

export function SignInPage() {
  const [accountId, setAccountId] = useState('')
  const [syncToken, setSyncToken] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [submitting, setSubmitting] = useState(false)
  const [appleEnabled, setAppleEnabled] = useState(false)
  const navigate = useNavigate()

  useEffect(() => {
    getAuthConfig()
      .then((config) => setAppleEnabled(config.appleEnabled))
      .catch(() => setAppleEnabled(false))
  }, [])

  async function handleSubmit(event: FormEvent) {
    event.preventDefault()
    setError(null)
    setSubmitting(true)
    try {
      await login(accountId.trim(), syncToken.trim())
      navigate('/', { replace: true })
    } catch (err) {
      setError(err instanceof ApiError ? err.message : 'Sign-in failed')
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <div className={styles.shell}>
      <form className={styles.card} onSubmit={handleSubmit}>
        <span className={styles.title}>Sign in to Quantivita</span>
        <span className={styles.subtitle}>
          Use the same account id and sync token the Quantivita iPhone app registered with the homeserver.
        </span>
        <label className={styles.field}>
          <span className={styles.fieldLabel}>Account ID</span>
          <input
            className={styles.input}
            value={accountId}
            onChange={(event) => setAccountId(event.target.value)}
            autoComplete="username"
            required
          />
        </label>
        <label className={styles.field}>
          <span className={styles.fieldLabel}>Sync token</span>
          <input
            className={styles.input}
            type="password"
            value={syncToken}
            onChange={(event) => setSyncToken(event.target.value)}
            autoComplete="current-password"
            required
          />
        </label>
        {error ? <span className={styles.error}>{error}</span> : null}
        <button className={styles.submit} type="submit" disabled={submitting}>
          {submitting ? 'Signing in…' : 'Sign in'}
        </button>
        {appleEnabled ? (
          <>
            <span className={styles.divider}>or</span>
            <a className={styles.appleButton} href={appleSignInUrl()}>
              Continue with Apple
            </a>
          </>
        ) : null}
      </form>
    </div>
  )
}
