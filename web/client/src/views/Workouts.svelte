<script lang="ts">
  import Measurements from '../components/Measurements.svelte'
  import EffortBadge from '../components/EffortBadge.svelte'
  import type { EntryRecord, SetRecord } from '../lib/backup'
  import type { Loaded } from '../lib/load'
  import type { SyncWorkout } from '../lib/sync'
  import { counts, entrySetCount, exercisesByIdentity, identity, workoutSetCount } from '../lib/training'
  import { count, date, duration, time, value, sideLabel } from '../lib/format'
  import { healthImportText, isBareStrengthTraining } from '../lib/measurements'
  import { idKey, type Contents } from '../lib/contents'
  import { newWorkout } from '../lib/editing'
  import { leave, saving, type Save } from '../lib/saving.svelte'
  import { go, href, stay } from '../lib/route.svelte'
  import { settings } from '../lib/settings.svelte'
  import ExerciseCard from '../components/ExerciseCard.svelte'
  import SessionEditor from '../components/SessionEditor.svelte'
  import SaveProblem from '../components/SaveProblem.svelte'

  /** The workouts, each to read, change or delete; new ones logged afterwards. */
  let { data, contents, selected, save }: {
    data: Loaded
    /** The same, to look up and to change. */
    contents: Contents
    selected?: string
    save: Save
  } = $props()

  const file = $derived(data.file)
  const records = $derived(exercisesByIdentity(file))
  const busy = $derived(saving.busy)
  const isNew = $derived(selected === 'new')
  let fresh = $state.raw<SyncWorkout | undefined>()
  let editing = $state<string | undefined>()

  function startNew(event: MouseEvent) {
    leave(event)
    if (event.defaultPrevented) return
    event.preventDefault()
    fresh = newWorkout()
    go({ page: 'workouts', id: 'new' })
  }

  /** With the workout in the address, so that whoever leaves the one leaves the other. */
  function edit(id: string) {
    editing = id
    stay({ page: 'workouts', id })
  }

  function stopEditing(event: MouseEvent) {
    leave(event)
    if (event.defaultPrevented) return
    saving.dirty = false
    saving.problem = undefined
    editing = undefined
  }

  async function onsave(next: SyncWorkout) {
    const base = contents.workouts.get(idKey(next.id))
    if (!(await save([base ? { op: 'putWorkout', workout: next, base } : { op: 'putWorkout', workout: next }]))) return
    saving.dirty = false
    editing = undefined
    if (isNew) go({ page: 'workouts', id: next.id })
  }

  async function ondelete() {
    const base = workout && contents.workouts.get(idKey(workout.id))
    if (!base || !confirm(`Delete ${base.name.trim() || 'this workout'} of ${date(base.date)}? It goes from your other devices too.`)) return
    if (!(await save([{ op: 'deleteWorkout', id: base.id, base }]))) return
    saving.dirty = false
    editing = undefined
    go({ page: 'workouts' })
  }

  const workouts = $derived([...(file.workouts ?? [])].sort((a, b) => b.date.localeCompare(a.date)))
  const months = $derived.by(() => {
    const groups: { label: string; workouts: typeof workouts }[] = []
    for (const workout of workouts) {
      const label = new Date(workout.date).toLocaleDateString(undefined, { month: 'long', year: 'numeric' })
      const last = groups.at(-1)
      if (last?.label === label) last.workouts.push(workout)
      else groups.push({ label, workouts: [workout] })
    }
    return groups
  })
  const workout = $derived(workouts.find((w) => idKey(w.id) === idKey(selected ?? '')) ?? workouts[0])
  // Another address: not editing the last one any more.
  $effect(() => {
    if (selected !== editing) editing = undefined
  })

  /** A set's number among its side's, as the app counts them. */
  function numbered(sets: SetRecord[]): { set: SetRecord; number: number }[] {
    const next = new Map<string, number>()
    return sets.map((set) => {
      const number = (next.get(set.side) ?? 0) + 1
      next.set(set.side, number)
      return { set, number }
    })
  }

  const modes: Record<string, string> = { oneSided: 'One side at a time', perSide: 'Left and right apart' }

  function filledValues(set: SetRecord) {
    return set.values.map((v) => ({ label: v.label, text: value(v, settings.unit) })).filter((v) => v.text !== '')
  }

  function exerciseHref(entry: EntryRecord) {
    return href({ page: 'exercises', identity: identity(entry.exercise, entry.catalogKey) })
  }
</script>

<div class="split">
  <aside class="stack">
  <div class="card">
    <div class="spread heading">
      <h3>Workouts</h3>
      <a class="button primary" href={href({ page: 'workouts', id: 'new' })} onclick={startNew}>New</a>
    </div>
    {#each months as month (month.label)}
      <h3 class="muted month">{month.label}</h3>
      <ul class="list">
        {#each month.workouts as w (w.id)}
          <li>
            <a class="item" href={href({ page: 'workouts', id: w.id })} aria-current={!isNew && w.id === workout?.id ? 'true' : undefined}>
              <span>
                {w.name.trim() || 'Workout'}
              </span>
              <span class="muted small">{date(w.date, 'short')}{isBareStrengthTraining(w) ? '' : ` · ${workoutSetCount(w)}`}</span>
            </a>
          </li>
        {/each}
      </ul>
    {:else}
      <p class="muted">No workouts yet.</p>
    {/each}
  </div>
  </aside>

  {#if isNew || (workout && editing === workout.id)}
    <div class="stack">
      <SaveProblem />
      {#if !isNew}<a href={href({ page: 'workouts', id: workout!.id })} onclick={stopEditing} class="back small">← Back to the workout</a>{/if}
      {#if isNew && !fresh}
        <p class="muted">Pick <a href={href({ page: 'workouts', id: 'new' })} onclick={startNew}>New</a> again to log a workout.</p>
      {:else}
        <SessionEditor
          kind="workout"
          session={isNew ? fresh! : contents.workouts.get(idKey(workout!.id))!}
          {isNew}
          {file}
          photoAddress={data.photoAddress}
          {busy}
          bind:dirty={saving.dirty}
          onsave={(next) => onsave(next as SyncWorkout)}
          {ondelete}
        />
      {/if}
    </div>
  {:else if workout}
    <article class="stack">
      <SaveProblem />
      <div class="card">
        <div class="spread">
          <h2>{workout.name.trim() || 'Workout'}</h2>
          <div class="row">
            <button onclick={() => edit(workout.id)} disabled={busy}>Edit</button>
            <button class="danger" onclick={ondelete} disabled={busy}>Delete</button>
          </div>
        </div>
        <p class="muted">
          {date(workout.date)}, {time(workout.date)}
          {#if workout.durationSeconds}· {duration(workout.durationSeconds)}{/if}
          {#if workout.gym}· {workout.gym}{/if}
          · {isBareStrengthTraining(workout) ? 'no exercises logged' : count(workoutSetCount(workout), 'set')}
        </p>
        {#if workout.healthImport}<p class="muted small origin">{healthImportText(workout.healthImport)}</p>{/if}
        {#if workout.notes.trim()}<p class="notes">{workout.notes}</p>{/if}
      </div>

      <Measurements {workout} />

      <div class="exercises" class:compact={settings.compact === 'on'}>
        {#each workout.exercises as entry, i (i)}
          <ExerciseCard
            name={entry.exercise}
            catalogKey={entry.catalogKey}
            exercise={records.get(identity(entry.exercise, entry.catalogKey))}
            photoAddress={data.photoAddress}
          >
            {#snippet head()}
              <div class="title">
                <h3><a href={exerciseHref(entry)}>{entry.exercise}</a></h3>
                <span class="muted small">
                  {modes[entry.mode] ? `${modes[entry.mode]} · ` : ''}{count(entrySetCount(entry), 'set')}
                </span>
              </div>
            {/snippet}
            {#if entry.notes.trim()}<p class="notes inside">{entry.notes}</p>{/if}
            {#if entry.sets.length}
              <table>
                <tbody>
                  {#each numbered(entry.sets) as { set, number }, k (k)}
                    <tr class:planned={!counts(set)}>
                      <td class="num">{sideLabel(set)}{number}</td>
                      <td>
                        {#each filledValues(set) as v, n (n)}
                          <span class="value" title={v.label}>{v.text}</span>
                        {:else}
                          <span class="muted">—</span>
                        {/each}
                      </td>
                      <td class="effort"><EffortBadge scale={entry.effortScale} effort={set.effort} /></td>
                      <td class="muted small state">{set.done === false ? 'planned' : ''}</td>
                    </tr>
                  {/each}
                </tbody>
              </table>
            {/if}
          </ExerciseCard>
        {/each}
      </div>
    </article>
  {/if}
</div>

<style>
  .exercises { display: grid; grid-template-columns: minmax(0, 1fr); gap: 1rem; }
  /* In their order row by row, two beside each other where the page has its full width. */
  .compact { grid-template-columns: repeat(auto-fill, minmax(min(100%, 26rem), 1fr)); }
  .split { display: grid; grid-template-columns: minmax(16rem, 22rem) 1fr; gap: 1rem; align-items: start; }
  .heading { align-items: center; margin-bottom: 0.5rem; }
  .back { text-decoration: none; color: var(--muted); }
  button:disabled { opacity: 0.45; cursor: default; }
  aside { position: sticky; top: 1rem; max-height: calc(100vh - 2rem); overflow-y: auto; }
  .month { font-size: 0.85rem; margin: 0.75rem 0.75rem 0.25rem; }
  .month:first-child { margin-top: 0; }
  .item {
    display: flex; justify-content: space-between; gap: 1rem; padding: 0.45rem 0.75rem;
    border-radius: 10px; text-decoration: none;
  }
  .item .small { flex: none; }
  .item:hover, .item[aria-current='true'] { background: var(--fill); }
  .item[aria-current='true'] { font-weight: 600; }
  /* The number of sets goes below a name that needs the line for itself. */
  .title { flex: 1; min-width: 0; display: flex; flex-wrap: wrap; align-items: baseline; justify-content: space-between; gap: 0 0.75rem; }
  h3 a { text-decoration: none; }
  h3 a:hover { text-decoration: underline; }
  .origin { margin: 0.25rem 0 0; }
  .notes { white-space: pre-wrap; margin: 0.5rem 0 0; }
  .inside { margin: 0; }
  .num { width: 3rem; color: var(--muted); font-variant-numeric: tabular-nums; }
  .value { margin-right: 1rem; font-variant-numeric: tabular-nums; }
  .planned { opacity: 0.5; }
  .state { text-align: right; }
  @media (max-width: 760px) {
    .split { grid-template-columns: 1fr; }
    aside { position: static; max-height: 18rem; }
  }
</style>
