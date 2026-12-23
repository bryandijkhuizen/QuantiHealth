import { useEffect, useRef, useState } from 'react'
import { APP_VERSION, WHATS_NEW, markSeen, pendingRelease } from '../lib/whatsNew'
import type { WhatsNewRelease } from '../lib/whatsNew'
import { DomainIcon } from './Icon'
import styles from './WhatsNewDialog.module.css'

type WhatsNewDialogProps = {
  release: WhatsNewRelease
  onClose: () => void
}

/** "What's New" dialog: what changed in one version, in plain language. */
export function WhatsNewDialog({ release, onClose }: WhatsNewDialogProps) {
  const ref = useRef<HTMLDialogElement>(null)

  useEffect(() => {
    const dialog = ref.current
    if (dialog && !dialog.open) dialog.showModal()
  }, [])

  return (
    <dialog ref={ref} className={styles.dialog} aria-labelledby="whats-new-title" onClose={onClose}>
      <div className={styles.header}>
        <h2 id="whats-new-title" className={styles.title}>
          What’s new in Quantivita
        </h2>
        <p className={styles.version}>Version {release.version}</p>
      </div>
      <ul className={styles.items}>
        {release.items.map((item) => (
          <li key={item.title} className={styles.item}>
            <span className={styles.icon} aria-hidden="true">
              <DomainIcon id={item.icon} size={20} />
            </span>
            <div className={styles.text}>
              <h3 className={styles.itemTitle}>{item.title}</h3>
              <p className={styles.itemDetail}>{item.detail}</p>
            </div>
          </li>
        ))}
      </ul>
      <form method="dialog">
        <button className={styles.done} type="submit" autoFocus>
          OK
        </button>
      </form>
    </dialog>
  )
}

/** Shows the dialog once per version, the first time the signed-in app is on screen. */
export function WhatsNewOnUpdate() {
  const [release, setRelease] = useState<WhatsNewRelease | null>(() => {
    if (import.meta.env.DEV && new URLSearchParams(window.location.search).has('whatsNewPreview')) {
      return WHATS_NEW[0] ?? null
    }
    return pendingRelease()
  })

  if (!release) return null
  return (
    <WhatsNewDialog
      release={release}
      onClose={() => {
        markSeen(APP_VERSION)
        setRelease(null)
      }}
    />
  )
}
