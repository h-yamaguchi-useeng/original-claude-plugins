import { expect, mock, test } from 'claude-code/testing'

const ROOT = 'C:\\Users\\tester\\Claude司令塔'
const now = Date.now()
const iso = (msAgo: number) => new Date(now - msAgo).toISOString()
const pad = (n: number) => String(n).padStart(2, '0')
const today = () => {
  const d = new Date()
  return `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}`
}

const ledger = {
  version: 1,
  tasks: [
    {
      id: 'task-1',
      title: '#123 担当者の返答待ち',
      status: 'waiting_external',
      waiting_for: '担当者からの返答',
      watch: { type: 'github_comment', repo: 'owner/repo', issue: 123, since: iso(86400000) },
    },
    { id: 'task-2', title: '仕様の判断', status: 'needs_decision', notes: 'A案かB案かを決めてほしい' },
    { id: 'task-3', title: '終わったもの', status: 'done' },
    { id: 'task-4', title: '期限切れの待ち', status: 'waiting_until', due_at: iso(3600000), next_check_at: iso(-3600000) },
  ],
}
const watchState = { 'task-1': { last_checked_at: iso(3 * 60000), last_result: '新しいコメントなし', last_error: null } }
const events =
  JSON.stringify({ at: iso(600000), kind: 'change', task_id: 'task-9', title: '前のタスク', summary: 'ファイルができた' }) + '\n'
const files: Record<string, string> = {
  [`${ROOT}\\tasks.json`]: JSON.stringify(ledger),
  [`${ROOT}\\state\\watch-state.json`]: JSON.stringify(watchState),
  [`${ROOT}\\config.json`]: JSON.stringify({ ai_check_daily_budget_usd: 1 }),
  [`${ROOT}\\state\\events.jsonl`]: events,
  [`${ROOT}\\state\\ai-usage-${today()}.json`]: JSON.stringify({ cost_usd: 0.012, checks: 3 }),
}

const PANE = {
  plugin: 'admy',
  component: 'Pane',
  requestId: 'admy-ledger',
  props: {
    title: 'アドミーさん',
    isFocused: false,
    bodyColumns: 60,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 60 },
    view: {},
  },
} as const

type Recorded = { argv: string[][]; prompts: string[] }

async function start($: Parameters<Parameters<typeof test>[1]>[0], on: Parameters<Parameters<typeof test>[1]>[1], stdout = '') {
  const rec: Recorded = { argv: [], prompts: [] }
  mock.clock(on)
  on('session.cwd', () => ({ value: ROOT }))
  on('command.register', () => ({ value: { command: 'admy' } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.status', () => ({ value: undefined }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('fs.read', (_, e) => {
    const text = files[e.path]
    if (text === undefined) throw new Error(`no file: ${e.path}`)
    return { value: text }
  })
  on('fs.stat', (_, e) => {
    const text = files[e.path]
    if (text === undefined) throw new Error(`no file: ${e.path}`)
    return { value: { size: new TextEncoder().encode(text).length } }
  })
  on('process.run', (_, e) => {
    rec.argv.push([...e.argv])
    return { value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('prompt.submit', (_, e) => {
    rec.prompts.push(e.text)
    return { text: e.text }
  })
  await $.session.start({ cwd: ROOT, surface: 'desktop', isInteractive: true })
  return rec
}

test('カード・最近の出来事・AI 判定の費用を、どの画面でも出す', async ($, on) => {
  await start($, on)
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    expect((await ui.find({ type: 'Text', text: /判断してほしいこと: A案かB案/ }))?.text).toContain('A案かB案')
    expect((await ui.find({ type: 'Text', text: /GitHub コメント ・ 前回 3分前/ }))?.text).toContain('新しいコメントなし')
    expect((await ui.find({ type: 'Text', text: /期限 .* を過ぎています/ }))?.text).toContain('waiting_until')
    expect((await ui.find({ type: 'Text', text: /\[変化\] 前のタスク/ }))?.text).toContain('前のタスク')
    expect(await ui.find({ type: 'Text', text: /終わったもの/ })).toBeUndefined()
    expect(await ui.find({ type: 'Link' }), 'Link').toBeDefined()
    const bar = await ui.find({ type: 'Progress' })
    const label = await ui.find({ text: /AI 判定の今日の費用/ })
    expect(bar ?? label, `Progress（${surface}）`).toBeDefined()
    expect(JSON.stringify(bar ?? label)).toContain('0.012 / 1.00 USD')
    await ui.unmount()
  }
})

test('タスクのボタンは、そのタスクだけを確かめ、出来事があればセッションに知らせる', async ($, on) => {
  const ev = JSON.stringify({
    at: iso(0),
    kind: 'change',
    task_id: 'task-1',
    title: '#123 担当者の返答待ち',
    summary: 'owner/repo #123 に新しいコメントが 1 件',
    evidence: 'their-login: 確認しました',
    url: 'https://github.com/owner/repo/issues/123#issuecomment-1',
    origin_session: null,
  })
  const rec = await start($, on, ev + '\n')
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await ui.press({ key: 'check-task-1' })
  expect(rec.argv.length).toBe(1)
  expect(rec.argv[0]).toContain('-TaskId')
  expect(rec.argv[0]).toContain('task-1')
  expect(rec.prompts.length).toBe(1)
  expect(rec.prompts[0]).toContain('【アドミーさんへの知らせ】')
  expect(rec.prompts[0]).toContain('task-1')
  await ui.unmount()
})
