export type CardKind = 'decision' | 'overdue' | 'watch' | 'wait'

export type Card = {
  id: string
  title: string
  kind: CardKind
  status: string
  watchType: string | null
  url: string | null
  waitingFor: string | null
  notes: string | null
  dueAt: string | null
  nextCheckAt: string | null
  lastCheckedAt: string | null
  lastResult: string | null
  lastError: string | null
  lastEventAt: string | null
  // 登録元のセッション（local_…）。ここで直接登録したタスクは null
  originSession: string | null
}

export type EventRow = { at: string; kind: string; taskId: string | null; title: string | null; summary: string }

export type Usage = { cost: number; cap: number; checks: number }

export type LedgerView = {
  at: string
  cards: Card[]
  events: EventRow[]
  usage: Usage
  error: string | null
}

export type Tick = {
  at: string
  events: number
  error: string | null
  taskId: string | null
}

declare module 'claude-code' {
  interface PluginState {
    admy: {
      view: Shaped<LedgerView | null>
      tick: Shaped<Tick | null>
      expanded: Shaped<string[]>
      showAll: Shaped<boolean>
      dismissed: Shaped<string[]>
      requested: Shaped<string[]>
      opening: Shaped<string[]>
    }
  }
}
