// ACK-COPY: every copy is the shared clipboard. It copies its text, ticks 「已复制」 for a moment, and says so when it cannot.
import { afterEach, describe, expect, it, vi } from 'vitest'
import { act, fireEvent, render, screen } from '@testing-library/react'
import { t } from '../i18n'
import { CopyButton, copiedFor } from '.'

describe('CopyButton (ACK-COPY)', () => {
  afterEach(() => { vi.useRealTimers(); vi.unstubAllGlobals() })

  it('copies its text, then ticks 已复制 and goes back', async () => {
    vi.useFakeTimers()
    const writeText = vi.fn(() => Promise.resolve())
    vi.stubGlobal('navigator', { ...navigator, clipboard: { writeText } })
    render(<CopyButton text="https://example.org/a" show of="甲" />)
    expect(screen.getByText('https://example.org/a')).toBeTruthy()
    await act(async () => { fireEvent.click(screen.getByRole('button', { name: `${t('action.copy.action')} 甲` })) })
    expect(writeText).toHaveBeenCalledWith('https://example.org/a')
    expect(screen.getByRole('button', { name: t('action.copied.status') }).dataset.state).toBe('copied')
    act(() => { vi.advanceTimersByTime(copiedFor) })
    expect(screen.getByRole('button', { name: `${t('action.copy.action')} 甲` })).toBeTruthy()
  })

  it('says it could not copy when the clipboard refuses', async () => {
    vi.stubGlobal('navigator', { ...navigator, clipboard: { writeText: () => Promise.reject(new Error('no')) } })
    Object.assign(document, { execCommand: () => false })
    render(<CopyButton text="x" />)
    await act(async () => { fireEvent.click(screen.getByRole('button')) })
    expect(screen.getByRole('button', { name: t('action.copy.failed.error') }).dataset.state).toBe('failed')
  })
})
