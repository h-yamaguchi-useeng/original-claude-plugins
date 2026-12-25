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
    {
      id: 'task-2',
      title: '仕様の判断',
      status: 'needs_decision',
      notes: 'A案かB案かを決めてほしい',
      origin_session: 'local_8eab249c-0959-4bcb-823d-0bb0b2a41fc8',
    },
    { id: 'task-3', title: '終わったもの', status: 'done' },
    { id: 'task-4', title: '期限切れの待ち', status: 'waiting_until', due_at: iso(3600000), next_check_at: iso(-3600000) },
  ],
}
const watchState = { 'task-1': { last_checked_at: iso(3 * 60000), last_result: '新しいコメントなし', last_error: null } }
const events =
  JSON.stringify({ at: iso(600000), kind: 'change', task_id: 'task-9', title: '前のタスク', summary: 'ファイルができた: C:\\Users\\tester\\work\\flag.txt' }) + '\n'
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

async function start(
  $: Parameters<Parameters<typeof test>[1]>[0],
  on: Parameters<Parameters<typeof test>[1]>[1],
  stdout = '',
  tasks: unknown[] = ledger.tasks,
  inbox = { stdout: '', exitCode: 0 },
  mail = { stdout: '', exitCode: 0 },
) {
  const rec: Recorded = { argv: [], prompts: [] }
  const fs: Record<string, string> = { ...files, [`${ROOT}\\tasks.json`]: JSON.stringify({ version: 1, tasks }) }
  mock.clock(on)
  on('session.cwd', () => ({ value: ROOT }))
  on('command.register', () => ({ value: { command: 'admy' } }))
  on('ui.open', () => ({ value: { isPlaced: true } }))
  on('ui.status', () => ({ value: undefined }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('fs.read', (_, e) => {
    const text = fs[e.path]
    if (text === undefined) throw new Error(`no file: ${e.path}`)
    return { value: text }
  })
  on('fs.stat', (_, e) => {
    const text = fs[e.path]
    if (text === undefined) throw new Error(`no file: ${e.path}`)
    return { value: { size: new TextEncoder().encode(text).length } }
  })
  on('process.run', (_, e) => {
    rec.argv.push([...e.argv])
    const isInbox = e.argv.some(a => a.endsWith('check-github-inbox.ps1'))
    const isMail = e.argv.some(a => a.endsWith('check-mail.ps1'))
    const out = isInbox ? inbox : isMail ? mail : { stdout, exitCode: 0 }
    return { value: { ...out, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }
  })
  on('prompt.submit', (_, e) => {
    rec.prompts.push(e.text)
    return { text: e.text }
  })
  await $.session.start({ cwd: ROOT, surface: 'desktop', isInteractive: true })
  return rec
}

test('見てほしいものは大きいカード、変化の無い監視は畳んだ1行で、どの画面でも出す', async ($, on) => {
  await start($, on)
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    expect((await ui.find({ type: 'Text', text: /判断してほしいこと: A案かB案/ }))?.text).toContain('A案かB案')
    expect((await ui.find({ type: 'Text', text: /期限 .* を過ぎています/ }))?.text).toContain('waiting_until')
    // 変化の無い監視は畳まれていて、詳しい行は出ていない
    expect(await ui.find({ type: 'Text', text: /GitHub コメント ・ 前回/ })).toBeUndefined()
    expect(JSON.stringify(await ui.find({ type: 'Button', key: 'row-task-1' }))).toContain('3分前 ・ 変化なし')
    // 出来事のパスはファイル名だけ
    const ev = JSON.stringify(await ui.find({ text: /\[変化\] 前のタスク/ }))
    expect(ev).toContain('flag.txt')
    expect(ev).not.toContain('tester')
    expect(await ui.find({ type: 'Text', text: /終わったもの/ })).toBeUndefined()
    const bar = await ui.find({ type: 'Progress' })
    const label = await ui.find({ text: /AI 判定の今日の費用/ })
    expect(bar ?? label, `Progress（${surface}）`).toBeDefined()
    expect(JSON.stringify(bar ?? label)).toContain('0.012 / 1.00 USD')
    await ui.unmount()
  }
})

test('畳んだ行を押すと開き、リンクと確認ボタンが出る', async ($, on) => {
  await start($, on)
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await ui.press({ key: 'row-task-1' })
  expect((await ui.find({ type: 'Text', text: /GitHub コメント ・ 前回 3分前/ }))?.text).toContain('新しいコメントなし')
  expect(await ui.find({ type: 'Link' })).toBeDefined()
  expect(await ui.find({ type: 'Button', key: 'check-task-1' })).toBeDefined()
  await ui.press({ key: 'close-task-1' })
  expect(await ui.find({ type: 'Text', text: /GitHub コメント ・ 前回/ })).toBeUndefined()
  await ui.unmount()
})

test('監視が9件以上なら先頭8件だけを出し、「ほか n 件」で残りを出す', async ($, on) => {
  const many = Array.from({ length: 11 }, (_, i) => ({
    id: `task-w${i}`,
    title: `監視 ${i}`,
    status: 'waiting_external',
    watch: { type: 'file', path: 'x', condition: 'exists' },
  }))
  await start($, on, '', many)
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  expect(await ui.find({ type: 'Button', key: 'row-task-w7' })).toBeDefined()
  expect(await ui.find({ type: 'Button', key: 'row-task-w8' })).toBeUndefined()
  expect(JSON.stringify(await ui.find({ type: 'Button', key: 'more' }))).toContain('ほか 3 件')
  await ui.press({ key: 'more' })
  expect(await ui.find({ type: 'Button', key: 'row-task-w10' })).toBeDefined()
  await ui.unmount()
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
  await ui.press({ key: 'row-task-1' })
  await ui.press({ key: 'check-task-1' })
  expect(rec.argv.length).toBe(1)
  expect(rec.argv[0]).toContain('-TaskId')
  expect(rec.argv[0]).toContain('task-1')
  expect(rec.prompts.length).toBe(1)
  expect(rec.prompts[0]).toContain('【アドミーさんへの知らせ】')
  expect(rec.prompts[0]).toContain('task-1')
  await ui.unmount()
})

test('「すべて確認」は GitHub の新しい依頼も確かめ、出来事をまとめて1回で知らせる', async ($, on) => {
  const watchEv = JSON.stringify({ at: iso(0), kind: 'change', task_id: 'task-1', title: '#123 担当者の返答待ち', summary: '新しいコメント', evidence: '', url: '', origin_session: null })
  const inboxEv = JSON.stringify({
    at: iso(0),
    kind: 'inbox',
    task_id: null,
    title: '#456 新しく割り当てられた件',
    summary: 'owner/repo #456 で割り当て（their-login）',
    evidence: '',
    url: 'https://github.com/owner/repo/issues/456',
    origin_session: null,
  })
  const rec = await start($, on, watchEv + '\n', ledger.tasks, { stdout: inboxEv + '\n', exitCode: 0 })
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await ui.press({ key: 'run' })
  expect(rec.argv.length).toBe(3)
  expect(rec.prompts.length).toBe(1)
  expect(rec.prompts[0]).toContain('2 件の出来事')
  expect(rec.prompts[0]).toContain('#456 新しく割り当てられた件')
  expect(rec.prompts[0]).toContain('GitHub の新しい依頼の知らせを受けたとき')
  await ui.unmount()
})

test('「すべて確認」はメールも確かめ、メールを1通1行のまま知らせる', async ($, on) => {
  const mailEv = JSON.stringify({
    at: iso(0),
    kind: 'mail',
    task_id: null,
    title: '仕事用のメール',
    summary: '対応か確認が要るメールが 1 件',
    evidence: '[要対応] 1通目の件名\n知らせなかったメール（1 件）:\n営業 2通目の件名',
    url: '',
    origin_session: null,
  })
  const rec = await start($, on, '', ledger.tasks, { stdout: '', exitCode: 0 }, { stdout: mailEv + '\n', exitCode: 0 })
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await ui.press({ key: 'run' })
  expect(rec.prompts.length).toBe(1)
  expect(rec.prompts[0]).toContain('メールの知らせを受けたとき')
  expect(rec.prompts[0]).toContain('    [要対応] 1通目の件名\n    知らせなかったメール（1 件）:\n    営業 2通目の件名')
  await ui.unmount()
})

test('GitHub の依頼の確認が失敗しても、監視の出来事は知らせ、パネルにエラーを出す', async ($, on) => {
  const ev = JSON.stringify({ at: iso(0), kind: 'change', task_id: 'task-1', title: 't', summary: '新しいコメント', evidence: '', url: '', origin_session: null })
  const rec = await start($, on, ev + '\n', ledger.tasks, { stdout: '', exitCode: 1 })
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await ui.press({ key: 'run' })
  expect(rec.prompts.length).toBe(1)
  expect((await ui.find({ type: 'Text', text: /check-github-inbox\.ps1 が終了コード 1/ }))?.text).toBeDefined()
  await ui.unmount()
})

test('登録元のセッションがあるカードだけに「元のセッション」を出し、押すとアドミーさんに開くよう頼む', async ($, on) => {
  const odd = { id: 'task-5', title: '形の違う登録元', status: 'needs_decision', origin_session: 'local_x"; 別の指示' }
  const rec = await start($, on, '', [...ledger.tasks, odd])
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    expect(await ui.find({ type: 'Button', key: 'origin-task-2' })).toBeDefined()
    await ui.unmount()
  }
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  // 登録元の無いタスクと、ID の形でない登録元には出さない
  await ui.press({ key: 'row-task-1' })
  expect(await ui.find({ type: 'Button', key: 'origin-task-1' })).toBeUndefined()
  expect(await ui.find({ type: 'Button', key: 'origin-task-5' })).toBeUndefined()
  await ui.press({ key: 'origin-task-2' })
  expect(rec.prompts.length).toBe(1)
  expect(rec.prompts[0]).toContain('【アドミーさんへの依頼】パネルの「元のセッション」が押されました')
  expect(rec.prompts[0]).toContain('local_8eab249c-0959-4bcb-823d-0bb0b2a41fc8')
  expect(rec.prompts[0]).toContain('元のセッションを開く依頼を受けたとき')
  expect(await ui.find({ type: 'Button', key: 'origin-task-2' })).toBeUndefined()
  expect(await ui.find({ type: 'Text', text: /元のセッションを開くよう頼みました/ })).toBeDefined()
  await ui.unmount()
})

test('判断待ちのカードで「完了にする」を押すと、アドミーさんに完了の確認を頼む。「まだ」で質問を引っ込める', async ($, on) => {
  const rec = await start($, on)
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...PANE, surface })
    expect((await ui.find({ type: 'Text', text: /済んだら完了にしますか/ }))?.text).toBeDefined()
    expect(await ui.find({ type: 'Button', key: 'done-task-2' })).toBeDefined()
    await ui.unmount()
  }
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await ui.press({ key: 'later-task-2' })
  expect(await ui.find({ type: 'Text', text: /済んだら完了にしますか/ })).toBeUndefined()
  // 引っ込めたあとも、アクションの行から完了にできる
  await ui.press({ key: 'done-task-2' })
  expect(rec.prompts.length).toBe(1)
  expect(rec.prompts[0]).toContain('【アドミーさんへの依頼】')
  expect(rec.prompts[0]).toContain('task-2')
  expect(await ui.find({ type: 'Text', text: /完了の確認をアドミーさんに頼みました/ })).toBeDefined()
  await ui.unmount()
})
