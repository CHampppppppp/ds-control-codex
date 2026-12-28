// 情境面板的名字跟着焦点所在的那一行走。主题清单里每一行都是同一个 setting（theme.current），
// 以前焦点换行时 key 没变，面板就一直写着第一行的名字（晴空）。
import { describe, expect, it } from 'vitest'
import { act, render, screen } from '@testing-library/react'
import { ContextPanel } from '.'

describe('情境面板', () => {
  it('names the focused row even when rows share a setting', () => {
    render(<>
      <button data-setting="theme.current" aria-label="晴空">晴空</button>
      <button data-setting="theme.current" aria-label="混凝土">混凝土</button>
      <ContextPanel items={{ 'theme.current': { about: '焦点停在哪套，界面就先换成哪套。' } }} />
    </>)
    act(() => screen.getByRole('button', { name: '晴空' }).focus())
    expect(screen.getByRole('heading', { name: '晴空' })).toBeTruthy()
    act(() => screen.getByRole('button', { name: '混凝土' }).focus())
    expect(screen.getByRole('heading', { name: '混凝土' })).toBeTruthy()
  })
})
