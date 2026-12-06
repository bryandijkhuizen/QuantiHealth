import type { OverviewResponse, SessionResponse } from './types'

class ApiError extends Error {
  status: number

  constructor(status: number, message: string) {
    super(message)
    this.status = status
  }
}

async function getJson<T>(path: string): Promise<T> {
  const response = await fetch(path, { credentials: 'include' })
  if (!response.ok) {
    throw new ApiError(response.status, `${path} failed with ${response.status}`)
  }
  return (await response.json()) as T
}

export function getSession() {
  return getJson<SessionResponse>('/api/me/session')
}

export function getAuthConfig() {
  return getJson<{ appleEnabled: boolean }>('/api/auth/config')
}

export function appleSignInUrl() {
  const returnTo = encodeURIComponent(`${window.location.origin}/`)
  return `/auth/apple/start?return_to=${returnTo}`
}

export function getOverview() {
  return getJson<OverviewResponse>('/api/me/overview')
}

export async function login(accountId: string, syncToken: string) {
  const response = await fetch('/api/accounts/login', {
    method: 'POST',
    credentials: 'include',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ accountId, syncToken }),
  })
  if (!response.ok) {
    const body = await response.json().catch(() => ({}))
    throw new ApiError(response.status, body.error || 'Sign-in failed')
  }
}

export async function logout() {
  await fetch('/api/logout', { method: 'POST', credentials: 'include' })
}

export { ApiError }
