<script lang="ts">
  import type { Loaded } from '../lib/load'
  import { capitalized, conflictText, operationText, plan, rebased, type InboxState, type Plan, type File } from '../lib/inbox'
  import { remove, send } from '../lib/dav'
  import { summarize } from '../lib/importing'

  /**
   * What the web app saved and the iPhone has not taken yet, and what the iPhone
   * would not apply: each to withdraw, apply anyway or drop. The same on
   * every page that edits.
   */
  let {
    data, planned, effective, reload, refreshInbox, busy = $bindable(false),
  }: {
    data: Loaded
    /** What the iPhone will make of each waiting file. */
    planned: Plan
    /** Everything once what waits is taken: what a conflict is measured by now. */
    effective: InboxState
    reload: () => Promise<void>
    refreshInbox: () => Promise<void>
    busy?: boolean
  } = $props()

  const inbox = $derived($state.snapshot(data.inbox))
  let problem = $state<string | undefined>()
  let note = $state<string | undefined>()

  async function act(work: () => Promise<void>) {
    busy = true
    problem = undefined
    note = undefined
    try {
      await work()
    } catch (error) {
      problem = error instanceof Error ? error.message : String(error)
    } finally {
      busy = false
    }
  }

  function withdraw(name: string) {
    act(async () => {
      const removed = await remove(data.user, name, 'waiting')
      // The iPhone may have taken more meanwhile, and uploaded: all anew.
      await reload()
      if (!removed) note = 'The iPhone had taken that change already.'
    })
  }

  function anyway(file: File) {
    if (!file.content.ok) return
    const operations = rebased(file.content.file.operations, effective)
    if (!confirm('Apply your change over what the iPhone has now? Its own change is replaced.')) return
    act(async () => {
      if (operations.length) await send(data.user, operations)
      await remove(data.user, file.name, 'conflicts')
      await refreshInbox()
    })
  }

  function drop(name: string) {
    act(async () => {
      await remove(data.user, name, 'conflicts')
      await refreshInbox()
    })
  }

  function saved(name: string): string {
    const stamp = name.match(/^(\d{4}-\d{2}-\d{2})T(\d{2})-(\d{2})-(\d{2})Z?/)
    if (!stamp) return name
    return new Date(`${stamp[1]}T${stamp[2]}:${stamp[3]}:${stamp[4]}Z`).toLocaleString(undefined, {
      month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit',
    })
  }

  function asks(file: File | undefined): string {
    if (!file?.content.ok) return ''
    const operations = file.content.file.operations
    // An import is one save of many changes: counted, not listed.
    return operations.length > 3 ? `${operations.length} changes saved at once` : capitalized(operations.map(operationText).join(', '))
  }

  /** Why a conflict waits, measured by today's state: the iPhone may have changed it back since. */
  function why(file: File): string {
    const outcome = plan([file], effective).outcomes[0]?.outcome
    if (outcome?.kind === 'conflict') return capitalized(conflictText(outcome.conflict))
    if (outcome?.kind === 'apply') return 'The iPhone refused it when it had changed the same thing; as it is now, it would apply.'
    return ''
  }
</script>

{#if problem}<div class="card small">⚠️ {problem}</div>{/if}
{#if note}<div class="card small">{note}</div>{/if}

{#if inbox.conflicts.length}
  <section class="card conflicts" aria-label="Not applied">
    <h3>⚠️ Not applied on the iPhone</h3>
    <ul class="files">
      {#each inbox.conflicts as file (file.name)}
        <li>
          {#if file.content.ok}
            <p><strong>{asks(file)}</strong> <span class="muted small">· saved {saved(file.name)}</span></p>
            <p class="small">{why(file)}</p>
            <div class="row">
              <button onclick={() => anyway(file)} disabled={busy} title="Over what the iPhone has now">Apply Mine Anyway</button>
              <button onclick={() => drop(file.name)} disabled={busy}>Drop Mine</button>
            </div>
          {:else}
            <p>⚠️ {file.name}: {file.content.tooNew ? 'written by a newer HippoTrophy Web' : 'cannot be read'}.</p>
            <button onclick={() => drop(file.name)} disabled={busy}>Remove</button>
          {/if}
        </li>
      {/each}
    </ul>
  </section>
{/if}

{#if inbox.waiting.length}
  <section class="card" aria-label="Waiting for the iPhone">
    <h3>Waiting for the iPhone</h3>
    <p class="muted small">Taken the next time the app opens, goes to the background or finishes a workout.</p>
    <ul class="files">
      {#each planned.outcomes as { name, outcome } (name)}
        <li class="spread">
          <span>
            {#if outcome.kind === 'apply'}
              {outcome.changes.length ? summarize(outcome.changes) : 'Nothing left to change'}
            {:else if outcome.kind === 'conflict'}
              ⚠️ {asks(inbox.waiting.find((f) => f.name === name))}: will not apply — {conflictText(outcome.conflict)}
            {:else if outcome.kind === 'tooNew'}
              ⚠️ Written by a newer HippoTrophy Web (format {outcome.version}); the iPhone needs an update
            {:else}
              ⚠️ {name} cannot be read
            {/if}
            <span class="muted small">· {saved(name)}</span>
          </span>
          <button onclick={() => withdraw(name)} disabled={busy}>Withdraw</button>
        </li>
      {/each}
    </ul>
  </section>
{/if}

<style>
  h3 { margin-bottom: 0.25rem; }
  .files { list-style: none; margin: 0; padding: 0; }
  p { margin: 0.25rem 0; }
  li { padding: 0.5rem 0; border-bottom: 1px solid var(--line); gap: 0.75rem; align-items: center; }
  li:last-child { border-bottom: 0; }
  .conflicts li { display: block; }
  button:disabled { opacity: 0.45; }
</style>
