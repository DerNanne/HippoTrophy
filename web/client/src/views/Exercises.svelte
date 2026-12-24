<script lang="ts">
  import type { BackupFile } from '../lib/backup'
  import { photoOf, type Loaded } from '../lib/load'
  import type { SyncExercise, SyncFieldMove, SyncMergeTarget, SyncOperation } from '../lib/sync'
  import { Progress, exerciseHistories } from '../lib/stats'
  import { category, exerciseKey, exercisesByIdentity, identity } from '../lib/training'
  import { count } from '../lib/format'
  import { isInUse, touched, type InboxState, type Plan } from '../lib/inbox'
  import { newExercise } from '../lib/exercises'
  import { leave, save as saveFile, saving } from '../lib/saving.svelte'
  import { go, href } from '../lib/route.svelte'
  import { settings } from '../lib/settings.svelte'
  import ExerciseHistory from '../components/ExerciseHistory.svelte'
  import InboxPanel from '../components/InboxPanel.svelte'
  import ExerciseEditor from '../components/ExerciseEditor.svelte'
  import MergeEditor from '../components/MergeEditor.svelte'
  import ExerciseTile from '../components/ExerciseTile.svelte'
  import {
    apply, categoryOptions, categoryTints, isNarrowed, mainMuscles, muscleFilterName, muscleOptions, offersOnlyOwn, type Filter, type MuscleFilter,
  } from '../lib/browsing'
  import { muscleNames } from '../lib/training'

  /** Every exercise with its progress; the user's own ones to make, change or delete. */
  let { data, file, planned, backup, selected, reload, refreshInbox }: {
    data: Loaded
    /** The backup with what waits applied. */
    file: BackupFile
    planned: Plan
    backup: InboxState
    selected?: string
    reload: () => Promise<void>
    refreshInbox: () => Promise<void>
  } = $props()

  /** Kept while the page is open, like the app's list. */
  let filter = $state<Filter>({ query: '', onlyOwn: false })

  const effective = $derived(planned.result)
  const changed = $derived(touched(backup, effective).exercises)
  const busy = $derived(saving.busy)
  const records = $derived(exercisesByIdentity(file))
  const histories = $derived(exerciseHistories(file))
  const exercises = $derived(
    [...new Set([...records.keys(), ...histories.keys()])].map((id) => {
      const entries = histories.get(id) ?? []
      const record = records.get(id)
      return {
        id,
        // The name the exercise has in the file; a gone one, its newest entry's.
        name: record?.name ?? entries[0]!.entry.exercise,
        category: category(record?.category),
        categoryName: record?.category,
        muscleGroupNames: record?.muscleGroupNames ?? [],
        secondaryMuscleGroupNames: record?.secondaryMuscleGroupNames ?? [],
        catalogKey: record?.catalogKey,
        photo: record?.photo != null ? photoOf(data, record.photo) : undefined,
        framing: record?.photoFraming,
        own: record != null && record.catalogKey == null,
        entries,
      }
    }),
  )
  const shown = $derived(apply(filter, exercises))
  const isNew = $derived(!data.readOnly && selected === 'new')
  const exercise = $derived(exercises.find((e) => e.id === selected) ?? shown.find((e) => e.entries.length) ?? shown[0])
  const progress = $derived(exercise && new Progress(exercise.entries))
  const ownRecord = $derived(exercise?.own ? effective.exercises.get(exerciseKey(exercise.name)) : undefined)
  let fresh = $state.raw<SyncExercise | undefined>()
  let editing = $state<string | undefined>()
  let merging = $state<string | undefined>()
  $effect(() => {
    if (exercise?.id !== editing) editing = undefined
    if (exercise?.id !== merging) merging = undefined
  })

  function startNew(event: MouseEvent) {
    leave(event)
    if (event.defaultPrevented) return
    event.preventDefault()
    fresh = newExercise()
    go({ page: 'exercises', identity: 'new' })
  }

  function stopEditing(event: MouseEvent) {
    leave(event)
    if (event.defaultPrevented) return
    saving.dirty = false
    editing = undefined
  }

  async function save(operations: SyncOperation[], then: () => void) {
    if (await saveFile(data.user, operations, refreshInbox)) then()
  }

  function onsave(next: SyncExercise) {
    const base = isNew ? undefined : ownRecord
    save([base ? { op: 'putExercise', exercise: next, base } : { op: 'putExercise', exercise: next }], () => {
      saving.dirty = false
      editing = undefined
      go({ page: 'exercises', identity: identity(next.name, undefined) })
    })
  }

  function ondelete() {
    const base = ownRecord
    if (!base) return
    const logged = exercise?.entries.length ?? 0
    const what = logged ? ` The ${count(logged, 'workout')} logged with it keep their values.` : ''
    if (!confirm(`Delete ${base.name}? It leaves your list when the iPhone takes the change.${what}`)) return
    save([{ op: 'deleteExercise', base }], () => {
      saving.dirty = false
      editing = undefined
      go({ page: 'exercises' })
    })
  }
  /** Whether the backup has a photo for the exercise — the web app only shows it, the iPhone keeps it. */
  function hasPhoto(name: string, catalogKey?: string) {
    return (file.exercises ?? []).some((e) => e.photo != null && (catalogKey != null ? e.catalogKey === catalogKey : e.catalogKey == null && exerciseKey(e.name) === exerciseKey(name)))
  }

  function onmerge(into: SyncMergeTarget, fields: SyncFieldMove[]) {
    const base = ownRecord
    if (!base) return
    save([{ op: 'mergeExercise', base, into, fields }], () => {
      merging = undefined
      go({ page: 'exercises', identity: identity(into.exercise.name, into.catalogKey) })
    })
  }

</script>

<div class="split">
  <aside class="stack">
  <InboxPanel {data} {planned} {effective} {reload} {refreshInbox} bind:busy={saving.busy} />
  <div class="card">
    <div class="spread heading">
      <h3>Exercises</h3>
      {#if !data.readOnly}<a class="button" href={href({ page: 'exercises', identity: 'new' })} onclick={startNew}>New</a>{/if}
    </div>
    <div class="row filters">
      <input type="search" placeholder="Search" bind:value={filter.query} aria-label="Search exercises" />
      {#if offersOnlyOwn(filter, exercises)}
        <button class="round" aria-pressed={filter.onlyOwn} onclick={() => (filter.onlyOwn = !filter.onlyOwn)} title="Only my exercises">Mine</button>
      {/if}
      <select
        class="round"
        class:on={filter.muscle != null}
        value={filter.muscle ?? ''}
        onchange={(e) => (filter.muscle = (e.currentTarget.value || undefined) as MuscleFilter | undefined)}
        aria-label="By muscle"
      >
        <option value="">All Muscles</option>
        {#each muscleOptions(filter, exercises) as m (m)}<option value={m}>{m === 'unfiled' ? '⚠️ ' : ''}{muscleFilterName(m)}</option>{/each}
      </select>
    </div>
    <div class="chips">
      {#if filter.muscle}
        <button class="chip picked" onclick={() => (filter.muscle = undefined)} aria-label="Show all muscles, not only {muscleFilterName(filter.muscle)}">
          {muscleFilterName(filter.muscle)} ✕
        </button>
      {/if}
      <button class="chip" aria-pressed={filter.category == null} onclick={() => (filter.category = undefined)}>All</button>
      {#each categoryOptions(filter, exercises) as c (c)}
        <button class="chip" aria-pressed={filter.category === c} onclick={() => (filter.category = c)}>
          {#if c}<span class="swatch" style:background={categoryTints[c]}></span>{/if}{c || 'No Category'}
        </button>
      {/each}
    </div>
    <ul class="list">
      {#each shown as e (e.id)}
        <li>
          <a class="item" href={href({ page: 'exercises', identity: e.id })} onclick={leave} aria-current={!isNew && e.id === exercise?.id ? 'true' : undefined}>
            <ExerciseTile catalogKey={e.catalogKey} photo={e.photo} framing={e.framing} name={e.name} category={e.category} />
            <span class="what">
              <span>
                {e.name}
                {#if e.own && changed.has(exerciseKey(e.name))}<span class="dot" title="Waiting for the iPhone">●</span>{/if}
              </span>
              <span class="muted small line">{mainMuscles(e).map((m) => muscleNames[m]).join(' · ')}</span>
            </span>
            <span class="muted small">{e.entries.length || ''}</span>
          </a>
        </li>
      {:else}
        <li class="muted">No exercise{isNarrowed(filter) ? ' matches' : ' yet'}.</li>
      {/each}
    </ul>
  </div>
  </aside>

  {#if isNew || (ownRecord && editing === exercise?.id)}
    <div class="stack">
      {#if saving.problem}<div class="card small">⚠️ {saving.problem}</div>{/if}
      {#if !isNew}<a href={href({ page: 'exercises', identity: exercise!.id })} onclick={stopEditing} class="back small">← Back to the exercise</a>{/if}
      {#if isNew && !fresh}
        <p class="muted">Pick <a href={href({ page: 'exercises', identity: 'new' })} onclick={startNew}>New</a> again to make an exercise.</p>
      {:else}
        <ExerciseEditor
          exercise={isNew ? fresh! : ownRecord!}
          {isNew}
          inbox={effective}
          inUse={!isNew && isInUse(effective, ownRecord!.name)}
          {busy}
          bind:dirty={saving.dirty}
          {onsave}
          {ondelete}
        />
      {/if}
    </div>
  {:else if ownRecord && merging === exercise?.id}
    <div class="stack">
      {#if saving.problem}<div class="card small">⚠️ {saving.problem}</div>{/if}
      <MergeEditor
        source={ownRecord}
        inbox={effective}
        workouts={exercise!.entries.length}
        sourceHasPhoto={hasPhoto(ownRecord.name)}
        targetHasPhoto={(t) => hasPhoto(t.exercise.name, t.catalogKey)}
        {busy}
        {onmerge}
        oncancel={() => (merging = undefined)}
      />
    </div>
  {:else if exercise && progress}
    <article class="stack">
      <div class="card">
        <div class="spread head">
          <span class="row title">
            <ExerciseTile catalogKey={exercise.catalogKey} photo={exercise.photo} framing={exercise.framing} name={exercise.name} category={exercise.category} width={120} />
            <span>
              <h2>{exercise.name}</h2>
              {#if mainMuscles(exercise).length || exercise.secondaryMuscleGroupNames.length}
                <span class="muted small">
                  {mainMuscles(exercise).map((m) => muscleNames[m]).join(' · ')}
                  {#if exercise.secondaryMuscleGroupNames.length}<span class="along">· {exercise.secondaryMuscleGroupNames.map((n) => muscleNames[n as keyof typeof muscleNames] ?? n).join(' · ')}</span>{/if}
                </span>
              {/if}
            </span>
          </span>
          <span class="row">
            <span class="muted small">{exercise.category ?? 'No Category'} · {count(exercise.entries.length, 'workout')}</span>
            {#if ownRecord && !data.readOnly}
              <button onclick={() => (editing = exercise.id)} disabled={busy}>Edit</button>
              <button onclick={() => (merging = exercise.id)} disabled={busy}>Merge…</button>
              <button class="danger" onclick={ondelete} disabled={busy}>Delete</button>
            {/if}
          </span>
        </div>
        {#if exercise.own && changed.has(exerciseKey(exercise.name))}<p class="small waiting">Changed here — waiting for the iPhone to take it.</p>{/if}
        {#if !exercise.own}<p class="muted small">{exercise.entries.length && !records.get(exercise.id) ? 'No longer in the list; what was logged stays.' : 'From the catalog: it changes with the app.'}</p>{/if}
        {#if !exercise.entries.length}
          <p class="muted">Nothing logged with it yet.</p>
        {/if}
      </div>
      {#if exercise.entries.length}
        <ExerciseHistory entries={exercise.entries} {progress} />
      {/if}
    </article>
  {/if}
</div>

<style>
  .split { display: grid; grid-template-columns: minmax(16rem, 22rem) 1fr; gap: 1rem; align-items: start; }
  .heading { align-items: center; margin-bottom: 0.5rem; }
  .button { background: var(--fill); border-radius: 8px; padding: 0.35rem 0.75rem; text-decoration: none; }
  .dot { color: var(--accent-text); font-size: 0.7rem; margin-left: 0.3rem; vertical-align: middle; }
  .danger { color: #ff3b30; }
  .waiting { margin: 0.25rem 0 0; color: var(--accent-text); }
  .back { text-decoration: none; color: var(--muted); }
  button:disabled { opacity: 0.45; cursor: default; }
  aside { position: sticky; top: 1rem; max-height: calc(100vh - 2rem); overflow-y: auto; }
  .filters { flex-wrap: nowrap; gap: 0.4rem; margin-bottom: 0.5rem; }
  input[type='search'] {
    flex: 1; min-width: 0; font: inherit; padding: 0.45rem 0.75rem; border-radius: 10px; border: 0;
    background: var(--fill); color: inherit;
  }
  .round {
    font: inherit; font-size: 0.85rem; border: 0; border-radius: 999px; padding: 0.4rem 0.7rem; background: var(--fill); color: inherit;
    max-width: 8.5rem;
  }
  .round[aria-pressed='true'], .round.on { background: var(--accent); color: #fff; }
  .chips { display: flex; flex-wrap: wrap; gap: 0.3rem; margin-bottom: 0.5rem; }
  .chip { border-radius: 999px; padding: 0.25rem 0.65rem; font-size: 0.85rem; display: inline-flex; align-items: center; gap: 0.35rem; }
  .chip[aria-pressed='true'] { background: var(--text, currentColor); color: var(--bg); }
  .chip.picked { background: var(--accent); color: #fff; }
  .swatch { width: 0.55rem; height: 0.55rem; border-radius: 50%; display: inline-block; }
  .item {
    display: flex; align-items: center; gap: 0.65rem; padding: 0.35rem 0.6rem;
    border-radius: 10px; text-decoration: none;
  }
  .what { flex: 1; min-width: 0; display: flex; flex-direction: column; }
  .line { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  .head { flex-wrap: wrap; align-items: center; }
  .title { align-items: center; gap: 0.9rem; flex-wrap: nowrap; flex: 1 1 18rem; min-width: 0; }
  .title h2 { margin: 0 0 0.15rem; }
  .along { opacity: 0.7; }
  .item:hover, .item[aria-current='true'] { background: var(--fill); }
  .item[aria-current='true'] { font-weight: 600; }
  @media (max-width: 760px) {
    .split { grid-template-columns: 1fr; }
    aside { position: static; max-height: 18rem; }
  }
</style>
