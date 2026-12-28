import { describe, expect, it } from 'vitest'
import { t } from '../i18n'
import { collectNotices, noticeCount, type NoticeSources } from './notices'

const base = (): NoticeSources => ({
  snapshot: { connection: { state: 'connected', transport: 'usb', deviceName: null, hidCount: 1 }, desktopEnabled: true, sticksEnabled: true,
    permissions: { accessibility: 'authorized', inputMonitoring: 'authorized', microphone: 'authorized' } } as unknown as NoticeSources['snapshot'],
  error: null, stale: false, fields: [], diagnostics: [], refresh: null, rejectedChange: false,
})

describe('notice center items (TASTE-402)', () => {
  it('is empty when all is well', () => {
    expect(collectNotices(base())).toEqual([])
  })

  it('sorts what needs doing, what failed and what merely is, and counts only the first two', () => {
    const from = base()
    Object.assign(from.snapshot!, { desktopEnabled: false, sticksEnabled: false, permissions: { accessibility: 'denied', inputMonitoring: 'authorized', microphone: 'authorized' } })
    Object.assign(from, { error: { message: '写不进去' }, fields: [{ path: '$.a', message: '数值非法' }, { path: '$.b', message: '数值非法' }], rejectedChange: true })
    const items = collectNotices(from)
    expect(items.filter(item => item.group === 'todo').map(item => item.id)).toEqual(['permission.accessibility', 'desktop'])
    expect(items.filter(item => item.group === 'error').map(item => item.id)).toEqual(['operation', 'field.数值非法', 'rejected'])
    expect(items.filter(item => item.group === 'state').map(item => item.id)).toEqual(['sticks'])
    expect(noticeCount(items)).toBe(5)
    expect(items.find(item => item.id === 'permission.accessibility')).toMatchObject({ action: { kind: 'grant', permission: 'accessibility', label: t('topbar.permissions.grant.action') } })
  })

  it('says what happened and what to do for a lost controller; handing it to a game is only a state', () => {
    const from = base()
    Object.assign(from.snapshot!.connection, { state: 'notDetected' })
    expect(collectNotices(from)[0]).toMatchObject({ group: 'todo', title: t('connection.missing.status'), detail: t('notices.connection.hint'), action: { kind: 'refresh' } })
    Object.assign(from.snapshot!.connection, { state: 'handedBack' })
    expect(collectNotices(from)[0]).toMatchObject({ group: 'state' })
  })

  it('asks for a restart only once the audio service has been stuck a minute', () => {
    const from = base()
    Object.assign(from.snapshot!, { microphone: { busy: true, stuckSeconds: 20 } })
    expect(collectNotices(from)[0]).toMatchObject({ id: 'audio', group: 'state', action: undefined })
    Object.assign(from.snapshot!, { microphone: { busy: true, stuckSeconds: 95 } })
    expect(collectNotices(from)[0]).toMatchObject({ id: 'audio', group: 'todo', action: { kind: 'restartAudio' } })
  })
})

describe('a recording that stopped on its own (REC-LEVEL F1)', () => {
  it('says what stopped and why, for two minutes', () => {
    const from = { ...base(), now: 1_000_000 }
    Object.assign(from.snapshot!, { recordingStop: { id: 3, kind: 'memo', reason: 'deviceLost', at: 1_000_000 - 5_000 } })
    expect(collectNotices(from)).toEqual([{ id: 'recordingStop.3', group: 'error', title: t('sound.stop.line.error', { what: t('sound.stop.recording.name'), why: t('sound.stop.deviceLost.hint') }) }])
    expect(collectNotices({ ...from, now: 1_000_000 + 120_000 })).toEqual([])
  })
  it('names dictation and recognition apart from recording', () => {
    const from = { ...base(), now: 10 }
    Object.assign(from.snapshot!, { recordingStop: { id: 1, kind: 'dictation', reason: 'controllerLost', at: 10 } })
    expect(collectNotices(from)[0].title).toBe(t('sound.stop.line.error', { what: t('sound.stop.dictation.name'), why: t('sound.stop.controllerLost.hint') }))
    Object.assign(from.snapshot!, { recordingStop: { id: 2, kind: 'transcribe', reason: 'error', at: 10 } })
    expect(collectNotices(from)[0].title).toBe(t('sound.stop.line.error', { what: t('sound.stop.transcribe.name'), why: t('sound.stop.error.hint') }))
  })
})
