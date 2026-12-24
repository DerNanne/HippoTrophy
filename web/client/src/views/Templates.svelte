<script lang="ts">
  import type { BackupFile } from '../lib/backup'
  import type { Loaded } from '../lib/load'
  import type { SyncOperation, SyncTemplate } from '../lib/sync'
  import { idKey, inOrder, touched, type InboxState, type Plan } from '../lib/inbox'
  import { newTemplate } from '../lib/editing'
  import { leave, save as saveFile, saving } from '../lib/saving.svelte'
  import { count } from '../lib/format'
  import { go, href } from '../lib/route.svelte'
  import InboxPanel from '../components/InboxPanel.svelte'
  import SessionEditor from '../components/SessionEditor.svelte'
  import TemplateCard from '../components/TemplateCard.svelte'
  import { dayLabel, plannedByDay, plannedCopy } from '../lib/planning'
  import { daysLeft, deleted, restored, trashDays } from '../lib/trash'

  /**
   * The backup is what the iPhone had at its last upload; what the web app saved
   * since waits in the inbox. The page shows the templates as the iPhone
   * will have them once it takes those, and every new change builds on that.
   */
  let { data, file, planned, backup, selected, reload, refreshInbox }: {
    data: Loaded
    /** The backup with what waits applied. */
    file: BackupFile
    planned: Plan
    /** The backup's own state, before what waits. */
    backup: InboxState
    selected?: string
    reload: () => Promise<void>
    refreshInbox: () => Promise<void>
  } = $props()

  const effective = $derived(planned.result)
  const changed = $derived(touched(backup, effective).ids)
  const all = $derived(inOrder(effective))
  const kept = $derived(all.filter((t) => !t.deletedAt && !t.plannedFor))
  /** For one day, the earliest first: they stand before the others, as in the app. */
  const upcoming = $derived(plannedByDay(all.filter((t) => !t.deletedAt)))
  /** Recently Deleted, the latest first. */
  const trash = $derived(all.filter((t) => t.deletedAt).sort((a, b) => b.deletedAt!.localeCompare(a.deletedAt!) || a.name.localeCompare(b.name)))

  let fresh = $state.raw<SyncTemplate | undefined>()
  const isNew = $derived(!data.readOnly && selected === 'new')
  const picked = $derived(isNew ? undefined : all.find((t) => idKey(t.id) === idKey(selected ?? '')))
  /** Opened with the trash can; a link to a deleted template opens it too. */
  let trashOpen = $state(false)
  const inTrash = $derived(!isNew && trash.length > 0 && (picked ? picked.deletedAt != null : trashOpen))
  const template = $derived(isNew ? fresh : (picked ?? (inTrash ? trash[0] : (upcoming[0] ?? kept[0]))))
  const busy = $derived(saving.busy)

  function startNew(event: MouseEvent) {
    leave(event)
    if (event.defaultPrevented) return
    event.preventDefault()
    fresh = newTemplate('')
    go({ page: 'templates', id: 'new' })
  }

  /** A copy for one day, opened as a new one; the template stays as it is. */
  function onplan() {
    const base = template && effective.templates.get(idKey(template.id))
    if (!base || (saving.dirty && !confirm('Leave without saving your changes?'))) return
    fresh = plannedCopy(base)
    go({ page: 'templates', id: 'new' })
  }

  async function save(operations: SyncOperation[], then?: () => void) {
    if (await saveFile(data.user, operations, refreshInbox)) then?.()
  }

  function onsave(next: SyncTemplate) {
    const base = effective.templates.get(idKey(next.id))
    save([base ? { op: 'putTemplate', template: next, base } : { op: 'putTemplate', template: next }], () => {
      if (isNew) {
        saving.dirty = false
        go({ page: 'templates', id: next.id })
      }
    })
  }

  function ondelete() {
    const base = template && effective.templates.get(idKey(template.id))
    if (!base || !confirm(`Delete "${base.name || 'Template'}"? You can restore it for ${trashDays} days. After that it is deleted for good.`)) return
    save([{ op: 'putTemplate', template: deleted(base), base }], () => {
      saving.dirty = false
      trashOpen = false
      go({ page: 'templates' })
    })
  }

  // MARK: Recently Deleted

  function openTrash(open: boolean) {
    if (saving.dirty && !confirm('Leave without saving your changes?')) return
    saving.dirty = false
    trashOpen = open
    go({ page: 'templates' })
  }

  /** Back on the shelf, first in line as in the app. */
  function onrestore() {
    const base = template && effective.templates.get(idKey(template.id))
    if (!base) return
    const id = idKey(base.id)
    save([
      { op: 'putTemplate', template: restored(base), base },
      { op: 'orderTemplates', ids: [id, ...effective.order.filter((other) => other !== id)] },
    ], () => {
      trashOpen = false
      go({ page: 'templates', id: base.id })
    })
  }

  function deleteForGood(templates: SyncTemplate[]) {
    const what = templates.length === 1 ? `"${templates[0]!.name || 'Template'}"` : count(templates.length, 'template')
    if (!confirm(`Delete ${what} for good? This cannot be undone. Workouts started from ${templates.length === 1 ? 'it' : 'them'} stay as they are.`)) return
    save(templates.map((base) => ({ op: 'deleteTemplate', id: base.id, base })), () => {
      trashOpen = true
      go({ page: 'templates' })
    })
  }

  // MARK: The order

  let ordering = $state.raw<SyncTemplate[] | undefined>()

  function move(index: number, direction: -1 | 1) {
    if (!ordering) return
    const next = [...ordering]
    const to = index + direction
    if (to < 0 || to >= next.length) return
    ;[next[index], next[to]] = [next[to]!, next[index]!]
    ordering = next
  }

  /** The kept templates in their new order, in the places they had; deleted and planned ones stay where they are. */
  function saveOrder() {
    if (!ordering) return
    const moved = ordering.map((t) => idKey(t.id))
    const places = new Set(moved)
    let k = 0
    const ids = effective.order.map((id) => (places.has(id) ? moved[k++]! : id))
    save([{ op: 'orderTemplates', ids }], () => (ordering = undefined))
  }

  function exercises(t: SyncTemplate): string {
    return count(t.exercises.length, 'exercise')
  }
</script>

<div class="split">
  <aside class="stack">
    <InboxPanel {data} {planned} {effective} {reload} {refreshInbox} bind:busy={saving.busy} />

    <div class="card">
      <div class="spread heading">
        <h3>{inTrash ? 'Recently Deleted' : 'Templates'}</h3>
        <div class="row">
          {#if inTrash}
            {#if !data.readOnly}<button class="danger" onclick={() => deleteForGood(trash)} disabled={busy}>Delete All</button>{/if}
            <button onclick={() => openTrash(false)}>Done</button>
          {:else if ordering}
            <button onclick={() => (ordering = undefined)} disabled={busy}>Cancel</button>
            <button class="primary" onclick={saveOrder} disabled={busy}>Save Order</button>
          {:else}
            {#if !data.readOnly}
              <button onclick={() => (ordering = kept)} disabled={busy || kept.length < 2 || saving.dirty}>Reorder</button>
              <a class="button" href={href({ page: 'templates', id: 'new' })} onclick={startNew}>New</a>
            {/if}
            {#if trash.length}
              <button class="icon" onclick={() => openTrash(true)} title="Recently Deleted" aria-label="Recently Deleted">
                <svg viewBox="0 0 16 16" width="15" height="15" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                  <path d="M2.5 4h11M6 4V2.5h4V4M3.8 4l.7 9.5h7L12.2 4M6.6 6.5l.2 4.5M9.4 6.5l-.2 4.5" />
                </svg>
              </button>
            {/if}
          {/if}
        </div>
      </div>
      {#if ordering && !inTrash}
        <ul class="files">
          {#each ordering as t, i (t.id)}
            <li class="item spread">
              <span>{t.name || 'Template'}</span>
              <span class="row">
                <button onclick={() => move(i, -1)} disabled={i === 0} aria-label="Move {t.name} up">↑</button>
                <button onclick={() => move(i, 1)} disabled={i === ordering.length - 1} aria-label="Move {t.name} down">↓</button>
              </span>
            </li>
          {/each}
        </ul>
      {:else}
        {#each inTrash ? [{ title: '', list: trash }] : [{ title: 'Planned', list: upcoming }, { title: upcoming.length ? 'Any day' : '', list: kept }] as group (group.title)}
          {#if group.list.length}
            {#if group.title}<h4 class="muted group">{group.title}</h4>{/if}
            <ul class="list">
              {#each group.list as t (t.id)}
                <li>
                  <a
                    class="item"
                    href={href({ page: 'templates', id: t.id })}
                    onclick={leave}
                    aria-current={!isNew && template && idKey(t.id) === idKey(template.id) ? 'true' : undefined}
                  >
                    <span>
                      {t.name || 'Template'}
                      {#if changed.has(idKey(t.id))}<span class="dot" title="Waiting for the iPhone">●</span>{/if}
                    </span>
                    <span class="muted small">{t.deletedAt ? `${count(daysLeft(t.deletedAt), 'day')} left` : t.plannedFor ? dayLabel(t.plannedFor) : exercises(t)}</span>
                  </a>
                </li>
              {/each}
            </ul>
          {/if}
        {/each}
        {#if !inTrash && !kept.length && !upcoming.length}<p class="muted">No templates yet.</p>{/if}
      {/if}
    </div>
  </aside>

  <div class="stack">
    {#if saving.problem}<div class="card small">⚠️ {saving.problem}</div>{/if}
    {#if template && (template.deletedAt || data.readOnly)}
      <TemplateCard
        {template}
        readOnly={data.readOnly}
        waiting={changed.has(idKey(template.id))}
        {busy}
        {onrestore}
        ondelete={() => deleteForGood([template])}
      />
    {:else if template}
      <SessionEditor
        kind="template"
        session={template}
        {isNew}
        {file}
        waiting={changed.has(idKey(template.id))}
        {busy}
        bind:dirty={saving.dirty}
        onsave={(next) => onsave(next as SyncTemplate)}
        {onplan}
        {ondelete}
      />
    {:else if isNew}
      <p class="muted">Pick <a href={href({ page: 'templates', id: 'new' })} onclick={startNew}>New</a> again to start a template.</p>
    {/if}
  </div>
</div>

<style>
  .split { display: grid; grid-template-columns: minmax(17rem, 24rem) 1fr; gap: 1rem; align-items: start; }
  aside { position: sticky; top: 1rem; max-height: calc(100vh - 2rem); overflow-y: auto; }
  .heading { align-items: center; margin-bottom: 0.5rem; }
  .files { list-style: none; margin: 0; padding: 0; }
  .group { font-size: 0.85rem; font-weight: 500; margin: 0.75rem 0.75rem 0.25rem; }
  .item {
    display: flex; justify-content: space-between; gap: 1rem; padding: 0.45rem 0.75rem;
    border-radius: 10px; text-decoration: none; align-items: center;
  }
  a.item:hover, .item[aria-current='true'] { background: var(--fill); }
  .item[aria-current='true'] { font-weight: 600; }
  .dot { color: var(--accent-text); font-size: 0.7rem; margin-left: 0.3rem; vertical-align: middle; }
  .button {
    background: var(--fill); border-radius: 8px; padding: 0.35rem 0.75rem; text-decoration: none;
  }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  .danger { color: #ff3b30; }
  .icon { display: inline-flex; align-items: center; color: var(--accent-text); }
  button:disabled { opacity: 0.45; cursor: default; }
  @media (max-width: 760px) {
    .split { grid-template-columns: 1fr; }
    aside { position: static; max-height: none; }
  }
</style>
