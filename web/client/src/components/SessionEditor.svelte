<script lang="ts">
  import { onDestroy, untrack } from 'svelte'
  import type { BackupFile, ExerciseRecord } from '../lib/backup'
  import { syncDate, type SyncTemplate, type SyncWorkout } from '../lib/sync'
  import { same } from '../lib/inbox'
  import {
    addEntry, blocks, choosableExercises, exerciseOf, fromLocalInput, localInput, moveEntry, newEntry, parseDuration, removeEntry,
  } from '../lib/editing'
  import { duration } from '../lib/format'
  import { dayKey, startOfDay } from '../lib/calendar'
  import { onDay } from '../lib/planning'
  import { identity } from '../lib/training'
  import EntryEditor from './EntryEditor.svelte'

  type Session = SyncTemplate | SyncWorkout

  /**
   * A template or a trained workout, edited the same way: name, notes, gym
   * and the exercises with their sets. A workout also has its day and how
   * long it took, and its sets are done or not.
   */
  let {
    kind, session, isNew, file, waiting, busy, hint, dirty = $bindable(false), onsave, onplan, ondelete,
  }: {
    kind: 'template' | 'workout'
    /** As the iPhone will have it once what waits is taken: what a change builds on. */
    session: Session
    isNew: boolean
    file: BackupFile
    /** Changed by a save that waits for the iPhone. */
    waiting: boolean
    busy: boolean
    /** What becomes of a save. */
    hint: string
    dirty?: boolean
    onsave: (session: Session) => void
    /** Plans a workout from this template. */
    onplan?: () => void
    ondelete: () => void
  } = $props()

  // Replaced whole on every edit, never changed in place: the steps in
  // `editing.ts` take plain objects and give back new ones.
  let draft = $state.raw<Session>(untrack(() => structuredClone($state.snapshot(session))))
  // Starts again from the session when it is another one or became
  // different — after a save, say — and not each time the page reloads
  // the inbox, which would throw away what is being typed.
  let from = untrack(() => structuredClone($state.snapshot(session)))
  $effect(() => {
    const next = structuredClone($state.snapshot(session))
    if (next.id !== from.id || !same(next, from)) {
      from = next
      draft = structuredClone(next)
    }
  })
  $effect(() => {
    dirty = isNew || !same(draft, session)
  })
  onDestroy(() => (dirty = false))

  const today = () => syncDate(startOfDay(new Date(), 'local'))

  const logging = $derived(kind === 'workout')
  const template = $derived(kind === 'template' ? (draft as SyncTemplate) : undefined)
  const workout = $derived(kind === 'workout' ? (draft as SyncWorkout) : undefined)
  const exercises = $derived(choosableExercises(file))
  const gyms = $derived((file.gyms ?? []).map((g) => g.name))
  /** By identity, not by name: an own exercise may be named like one of the catalog's. */
  let adding = $state('')
  const catalogNames = $derived(new Set(exercises.filter((e) => e.catalogKey != null).map((e) => e.name)))
  const sharesName = (e: ExerciseRecord) => e.catalogKey == null && catalogNames.has(e.name)
  let durationText = $state('')
  let durationInvalid = $state(false)
  $effect(() => {
    const seconds = (draft as SyncWorkout).durationSeconds
    durationText = seconds != null ? duration(seconds) : ''
    durationInvalid = false
  })

  /** "A" and "B" for the two of a superset. */
  const superset = $derived.by(() => {
    const labels: (string | undefined)[] = []
    for (const block of blocks(draft)) {
      for (let i = 0; i < block.count; i++) labels.push(block.count > 1 ? String.fromCharCode(65 + i) : undefined)
    }
    return labels
  })
  const blockOf = $derived.by(() => {
    const all = blocks(draft)
    return draft.exercises.map((_, i) => all.findIndex((b) => i >= b.start && i < b.start + b.count))
  })
  const blockCount = $derived(blocks(draft).length)
  const title = $derived(
    isNew
      ? logging ? 'New Workout' : template?.plannedFor ? 'Plan Workout' : 'New Template'
      : session.name.trim() || (logging ? 'Workout' : 'Template'),
  )
  const canSave = $derived(!busy && dirty && (logging || draft.name.trim() !== ''))

  function add() {
    const exercise = exercises.find((e) => identity(e.name, e.catalogKey) === adding)
    if (!exercise) return
    draft = addEntry(draft, newEntry(exercise, file, logging))
    adding = ''
  }

  function setDuration() {
    const parsed = parseDuration(durationText)
    durationInvalid = parsed === undefined
    if (!parsed) return
    const { durationSeconds: _, ...rest } = draft as SyncWorkout
    draft = parsed.seconds != null ? { ...rest, durationSeconds: parsed.seconds } : rest
  }
</script>

<article class="stack">
  <div class="card stack head">
    <div class="spread">
      <h2>{title}</h2>
      {#if !isNew}
        <div class="row">
          {#if onplan}<button onclick={onplan} disabled={busy}>Plan Workout…</button>{/if}
          <button class="danger" onclick={ondelete} disabled={busy}>Delete</button>
        </div>
      {/if}
    </div>
    {#if waiting}
      <p class="small waiting">Changed here — waiting for the iPhone to take it.</p>
    {/if}
    <label>
      <span class="muted small">Name</span>
      <input value={draft.name} oninput={(e) => (draft = { ...draft, name: e.currentTarget.value })} placeholder={logging ? 'Workout' : 'Name'} />
    </label>
    {#if template}
      <div class="row fields">
        <label>
          <span class="muted small">Day</span>
          <select value={template.plannedFor ? 'one' : 'any'} onchange={(e) => (draft = onDay(template, e.currentTarget.value === 'one' ? today() : undefined))}>
            <option value="any">Any Day</option>
            <option value="one">One Day</option>
          </select>
        </label>
        {#if template.plannedFor}
          <label>
            <span class="muted small">Planned for</span>
            <input
              type="date"
              min={today() < template.plannedFor ? dayKey(new Date(), 'local') : undefined}
              value={dayKey(new Date(template.plannedFor), 'local')}
              onchange={(e) => {
                const day = new Date(`${e.currentTarget.value}T00:00`)
                if (!Number.isNaN(day.getTime())) draft = onDay(template, syncDate(day))
              }}
            />
          </label>
        {/if}
      </div>
      <p class="muted small hint">
        {template.plannedFor ? 'A planned workout: once you have trained it, it is gone.' : 'A template: it stays, however often you train it.'}
      </p>
    {/if}
    {#if workout}
      <div class="row fields">
        <label>
          <span class="muted small">When</span>
          <input
            type="datetime-local"
            value={localInput(workout.date)}
            onchange={(e) => {
              const value = fromLocalInput(e.currentTarget.value)
              if (value && value.slice(0, 16) !== workout.date.slice(0, 16)) draft = { ...draft, date: value }
            }}
          />
        </label>
        <label class:invalid={durationInvalid}>
          <span class="muted small">Duration</span>
          <input class="short" bind:value={durationText} onchange={setDuration} placeholder="min or h:mm:ss" aria-invalid={durationInvalid} />
        </label>
      </div>
    {/if}
    <label>
      <span class="muted small">Notes</span>
      <textarea rows="2" value={draft.notes} oninput={(e) => (draft = { ...draft, notes: e.currentTarget.value })}></textarea>
    </label>
    {#if gyms.length || draft.gym}
      <label>
        <span class="muted small">Gym</span>
        <select
          value={draft.gym ?? ''}
          onchange={(e) => {
            const { gym: _, ...rest } = draft
            draft = e.currentTarget.value ? { ...rest, gym: e.currentTarget.value } : rest
          }}
        >
          <option value="">None</option>
          {#each gyms as gym (gym)}<option value={gym}>{gym}</option>{/each}
          {#if draft.gym && !gyms.includes(draft.gym)}<option value={draft.gym}>{draft.gym}</option>{/if}
        </select>
      </label>
    {/if}
  </div>

  {#each draft.exercises as entry, i (i)}
    <EntryEditor
      {entry}
      {logging}
      exercise={exerciseOf(entry, file)}
      superset={superset[i]}
      first={blockOf[i] === 0}
      last={blockOf[i] === blockCount - 1}
      onchange={(changed) => (draft = { ...draft, exercises: draft.exercises.map((e, k) => (k === i ? changed : e)) })}
      onmove={(direction) => (draft = moveEntry(draft, i, direction))}
      onremove={() => (draft = removeEntry(draft, i))}
    />
  {:else}
    <p class="muted card">No exercises yet.</p>
  {/each}

  <div class="card row">
    <select bind:value={adding} aria-label="Exercise to add">
      <option value="">Add an exercise…</option>
      {#each exercises as exercise (identity(exercise.name, exercise.catalogKey))}
        <option value={identity(exercise.name, exercise.catalogKey)}>{exercise.name}{sharesName(exercise) ? ' (your own)' : ''}</option>
      {/each}
    </select>
    <button onclick={add} disabled={!adding}>Add</button>
  </div>

  <div class="bar row">
    <button class="primary" onclick={() => onsave({ ...draft, name: draft.name.trim() })} disabled={!canSave}>
      {busy ? 'Saving…' : isNew ? (logging ? 'Add Workout' : template?.plannedFor ? 'Add Planned Workout' : 'Add Template') : 'Save'}
    </button>
    <button onclick={() => (draft = structuredClone($state.snapshot(session)))} disabled={busy || !dirty || isNew}>Discard Changes</button>
    <span class="muted small">{hint}</span>
  </div>
</article>

<style>
  .head label { display: flex; flex-direction: column; gap: 0.15rem; }
  .fields { align-items: flex-start; gap: 1rem; }
  input, textarea, select {
    font: inherit; color: inherit; background: var(--fill); border: 1px solid transparent; border-radius: 6px; padding: 0.35rem 0.5rem;
  }
  .short { width: 9rem; }
  .invalid input { border-color: #ff9f0a; }
  textarea { resize: vertical; field-sizing: content; min-height: 2.5rem; }
  .head > label > input { font-size: 1.05rem; }
  .danger { color: #ff3b30; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  .primary:disabled, button:disabled { opacity: 0.45; cursor: default; }
  .hint { margin: 0; }
  .waiting { margin: 0; color: var(--accent-text); }
  .bar {
    position: sticky; bottom: 0; background: var(--bg); padding: 0.75rem 0; border-top: 1px solid var(--line);
  }
</style>
