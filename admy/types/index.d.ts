export type Row = { id: string; title: string; detail: string }

export type LedgerView = {
  at: string
  decisions: Row[]
  overdue: Row[]
  watching: Row[]
  waiting: Row[]
  error: string | null
}

export type Tick = {
  at: string
  events: number
  error: string | null
}

declare module 'claude-code' {
  interface PluginState {
    admy: { view: Shaped<LedgerView | null>; tick: Shaped<Tick | null> }
  }
}
