<script lang="ts">
  import type { SyncExercise, SyncFieldMove, SyncMergeTarget } from '../lib/sync'
  import { fieldTypeNames } from '../lib/exercises'
  import { merge, moves, suggested, type Mapping } from '../lib/merging'
  import { exerciseKey } from '../lib/training'
  import { count } from '../lib/format'
  import type { InboxState } from '../lib/inbox'

  /**
   * Folding one own exercise into another, as Merge Exercises on the iPhone:
   * pick what it goes into, say where each of its fields goes, and send it.
   * On the sync server what was logged with it moves at once; otherwise the
   * iPhone moves it when it takes the change.
   */
  let { source, inbox, workouts, sourceHasPhoto, targetHasPhoto, synced, busy, onmerge, oncancel }: {
    source: SyncExercise
    /** Everything once what waits is taken: what there is to merge into. */
    inbox: InboxState
    /** How many workouts are logged with it. */
    workouts: number
    sourceHasPhoto: boolean
    targetHasPhoto: (target: SyncMergeTarget) => boolean
    synced: boolean
    busy: boolean
    onmerge: (into: SyncMergeTarget, fields: SyncFieldMove[]) => void
    oncancel: () => void
  } = $props()

  type Choice = { id: string; target: SyncMergeTarget }
  const byName = (a: Choice, b: Choice) => a.target.exercise.name.localeCompare(b.target.exercise.name)
  const own = $derived(
    [...inbox.exercises.values()]
      .filter((e) => exerciseKey(e.name) !== exerciseKey(source.name))
      .map((exercise): Choice => ({ id: `own:${exerciseKey(exercise.name)}`, target: { exercise } }))
      .sort(byName),
  )
  const catalog = $derived(
    [...inbox.catalog.entries()].map(([catalogKey, exercise]): Choice => ({ id: `catalog:${catalogKey}`, target: { catalogKey, exercise } })).sort(byName),
  )

  let chosen = $state('')
  const choice = $derived([...own, ...catalog].find((c) => c.id === chosen))
  const target = $derived(choice?.target.exercise)
  const intoCatalog = $derived(choice?.target.catalogKey != null)
  let mapping = $state.raw<Mapping>(new Map())
  $effect(() => {
    mapping = target ? suggested(source, target) : new Map()
  })
  const result = $derived(target ? merge(source, target, mapping, intoCatalog) : undefined)
  const problem = $derived(result && 'problem' in result ? result.problem : undefined)
  // Only a mismatch of kind hides the fields: a mapping the user can fix shows them.
  const kindsMatch = $derived(
    !!target && source.tracksSets === target.tracksSets &&
      !((source.sides === 'both' && target.sides === 'one') || (source.sides === 'one' && target.sides === 'both')),
  )
  const photoGoes = $derived(!!choice && sourceHasPhoto && (intoCatalog || targetHasPhoto(choice.target)))

  function point(from: string, value: string) {
    const next = new Map(mapping)
    next.set(from, value === '' ? undefined : value)
    mapping = next
  }

  function send() {
    if (!choice || !target) return
    const moved = workouts === 1 ? 'The 1 workout logged with it moves over and keeps every value.' : `The ${count(workouts, 'workout')} logged with it move over and keep every value.`
    const photo = photoGoes ? ' Its photo is removed with it.' : ''
    if (!confirm(`Merge “${source.name}” into “${target.name}”? “${source.name}” leaves your list ${synced ? 'here and on your other devices' : 'when the iPhone takes the change'}. ${moved}${photo}`)) return
    onmerge(choice.target, moves(mapping, source))
  }
</script>

<article class="stack">
  <div class="card stack">
    <h2>Merge {source.name}</h2>
    <label>
      <span class="muted small">Into</span>
      <select bind:value={chosen}>
        <option value="">Choose…</option>
        {#if own.length}
          <optgroup label="Your exercises">
            {#each own as c (c.id)}<option value={c.id}>{c.target.exercise.name}</option>{/each}
          </optgroup>
        {/if}
        <optgroup label="Catalog">
          {#each catalog as c (c.id)}<option value={c.id}>{c.target.exercise.name}</option>{/each}
        </optgroup>
      </select>
    </label>
    <p class="small" class:problem={!!problem} class:muted={!problem}>
      {#if problem && (!kindsMatch || !source.fields.length)}
        {problem}
      {:else}
        {source.name} goes; everything ever logged with it moves to the second, which keeps its name, category and muscles.
      {/if}
    </p>
  </div>

  {#if target && kindsMatch && source.fields.length}
    <div class="card stack">
      <h3>Fields</h3>
      <p class="muted small">Where the values logged under each field of {source.name} go.</p>
      <table>
        <tbody>
          {#each source.fields as field (field.key)}
            <tr>
              <td>
                {field.label}
                {#if (fieldTypeNames[field.type] ?? field.type) !== field.label}<span class="muted small">{fieldTypeNames[field.type] ?? field.type}</span>{/if}
              </td>
              <td>→</td>
              <td>
                <select value={mapping.get(field.key) ?? ''} onchange={(e) => point(field.key, e.currentTarget.value)} aria-label="Where {field.label} goes">
                  {#each target.fields.filter((f) => f.type === field.type) as f (f.key)}<option value={f.key}>{f.label}</option>{/each}
                  {#if !intoCatalog}<option value="">New field “{field.label}”</option>{/if}
                </select>
              </td>
            </tr>
          {/each}
        </tbody>
      </table>
      {#if problem}<p class="small problem">{problem}</p>{/if}
    </div>
  {/if}

  <div class="bar row">
    <button class="primary" onclick={send} disabled={busy || !result || !!problem}>{busy ? 'Saving…' : 'Merge'}</button>
    <button onclick={oncancel} disabled={busy}>Cancel</button>
    <span class="muted small">
      {#if photoGoes}⚠️ Its photo is removed with it. {/if}
      {#if synced}
        Sync your iPhone first: a workout it has not sent yet would stay under the old name.
      {:else}
        The merge waits on the server until the iPhone takes it, with Undo there.
      {/if}
    </span>
  </div>
</article>

<style>
  label { display: flex; flex-direction: column; gap: 0.15rem; }
  select {
    font: inherit; color: inherit; background: var(--fill); border: 1px solid transparent; border-radius: 6px; padding: 0.35rem 0.5rem;
    max-width: 24rem;
  }
  .problem { color: #ff3b30; margin: 0; }
  p { margin: 0; }
  td { padding: 0.25rem 0.5rem 0.25rem 0; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  button:disabled { opacity: 0.45; cursor: default; }
  .bar { position: sticky; bottom: 0; background: var(--bg); padding: 0.75rem 0; border-top: 1px solid var(--line); }
</style>
