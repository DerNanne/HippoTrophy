<script lang="ts">
  import { onDestroy, untrack } from 'svelte'
  import type { SyncExercise } from '../lib/sync'
  import { same, type InboxState } from '../lib/inbox'
  import {
    addField, addableTypes, categories, fieldTypeNames, maxFields, moveField, muscleGroups, problem, removeField, sidesNames, toggleMuscle,
  } from '../lib/exercises'
  import { muscleNames, type MuscleGroup } from '../lib/training'
  import { duration } from '../lib/format'
  import { parseDuration } from '../lib/editing'

  /**
   * One of the user's own exercises: its name, category, muscles and rest
   * always; how it logs its sets only while nothing is logged with it — on
   * the iPhone the editor carries logged sets along, and the web app does not.
   */
  let {
    exercise, isNew, inbox, inUse, busy, hint, dirty = $bindable(false), onsave, ondelete,
  }: {
    exercise: SyncExercise
    isNew: boolean
    /** Everything once what waits is taken: where a name is checked. */
    inbox: InboxState
    inUse: boolean
    busy: boolean
    /** What becomes of a save. */
    hint: string
    dirty?: boolean
    onsave: (exercise: SyncExercise) => void
    ondelete: () => void
  } = $props()

  let draft = $state.raw<SyncExercise>(untrack(() => structuredClone($state.snapshot(exercise))))
  let from = untrack(() => structuredClone($state.snapshot(exercise)))
  $effect(() => {
    const next = structuredClone($state.snapshot(exercise))
    if (!same(next, from)) {
      from = next
      draft = structuredClone(next)
    }
  })
  $effect(() => {
    dirty = isNew || !same(draft, exercise)
  })
  onDestroy(() => (dirty = false))

  const blocked = $derived(problem(draft, inbox, isNew ? undefined : exercise))
  const shapeFree = $derived(isNew || !inUse)
  const hasWeight = $derived(draft.fields.some((f) => f.type === 'weight'))
  let adding = $state('')
  let restText = $state('')
  let restInvalid = $state(false)
  $effect(() => {
    restText = draft.restSeconds != null ? duration(draft.restSeconds) : ''
    restInvalid = false
  })

  function setRest() {
    // Rest is in seconds, typed as m:ss; plain numbers are seconds here.
    const plain = /^\d+$/.test(restText.trim())
    const parsed = plain ? { seconds: Number(restText.trim()) } : parseDuration(restText)
    restInvalid = parsed === undefined
    if (!parsed) return
    const { restSeconds: _, ...rest } = draft
    draft = parsed.seconds != null ? { ...rest, restSeconds: parsed.seconds } : rest
  }
</script>

<article class="stack">
  <div class="card stack form">
    <div class="spread">
      <h2>{isNew ? 'New Exercise' : exercise.name}</h2>
      {#if !isNew}<button class="danger" onclick={ondelete} disabled={busy}>Delete</button>{/if}
    </div>
    <label>
      <span class="muted small">Name</span>
      <input class="name" value={draft.name} oninput={(e) => (draft = { ...draft, name: e.currentTarget.value })} placeholder="Name" />
    </label>
    <div class="row fields">
      <label>
        <span class="muted small">Category</span>
        <select value={draft.category} onchange={(e) => (draft = { ...draft, category: e.currentTarget.value })}>
          <option value="">None</option>
          {#each categories as c (c)}<option value={c}>{c}</option>{/each}
        </select>
      </label>
      <label class:invalid={restInvalid}>
        <span class="muted small">Rest after a set</span>
        <input class="short" bind:value={restText} onchange={setRest} placeholder="as in Settings" aria-invalid={restInvalid} />
      </label>
    </div>
  </div>

  <div class="card">
    <h3>Muscles</h3>
    <p class="muted small">Tap once for a main muscle; along the way, in the second row.</p>
    {#each [['main', 'Main', draft.muscleGroupNames], ['secondary', 'Along the way', draft.secondaryMuscleGroupNames]] as const as [as, title, chosen] (as)}
      <div class="muscles">
        <span class="muted small">{title}</span>
        <div class="row">
          {#each muscleGroups as m (m)}
            <button class="chip" aria-pressed={chosen.includes(m)} onclick={() => (draft = toggleMuscle(draft, m, as))}>{muscleNames[m as MuscleGroup]}</button>
          {/each}
        </div>
      </div>
    {/each}
  </div>

  <div class="card stack">
    <h3>How it is logged</h3>
    {#if !shapeFree}
      <p class="muted small">Sets are logged with it already: fields, sides and help change on the iPhone, which carries those sets along.</p>
    {/if}
    <fieldset disabled={!shapeFree} class="stack">
      <div class="row">
        <label class="check"><input type="radio" checked={draft.tracksSets} onchange={() => (draft = { ...draft, tracksSets: true })} /> Sets</label>
        <label class="check"><input type="radio" checked={!draft.tracksSets} onchange={() => (draft = { ...draft, tracksSets: false })} /> Once per workout</label>
      </div>
      <label>
        <span class="muted small">Sides</span>
        <select value={draft.sides} onchange={(e) => (draft = { ...draft, sides: e.currentTarget.value })}>
          <option value="both">{sidesNames.both}</option>
          <option value="one">{sidesNames.one}</option>
          {#if draft.sides === 'either'}<option value="either">{sidesNames.either}</option>{/if}
        </select>
      </label>
      <label class="check" title={hasWeight ? '' : 'Needs a weight field'}>
        <input type="checkbox" checked={draft.offersAssistance} disabled={!hasWeight}
          onchange={(e) => (draft = { ...draft, offersAssistance: e.currentTarget.checked })} />
        Can be logged assisted (machine help instead of weight)
      </label>
      <table>
        <tbody>
          {#each draft.fields as field, i (field.key)}
            <tr>
              <td class="type muted small">{fieldTypeNames[field.type] ?? field.type}</td>
              <td>
                {#if field.type === 'weight' || field.type === 'reps'}
                  {field.label}
                {:else}
                  <input value={field.label} placeholder="Title"
                    oninput={(e) => (draft = { ...draft, fields: draft.fields.map((f, k) => (k === i ? { ...f, label: e.currentTarget.value } : f)) })} />
                {/if}
              </td>
              <td class="end">
                <button onclick={() => (draft = moveField(draft, i, -1))} disabled={i === 0} aria-label="Move up">↑</button>
                <button onclick={() => (draft = moveField(draft, i, 1))} disabled={i === draft.fields.length - 1} aria-label="Move down">↓</button>
                <button onclick={() => (draft = removeField(draft, i))} aria-label="Remove {field.label || 'field'}">✕</button>
              </td>
            </tr>
          {/each}
        </tbody>
      </table>
      {#if draft.fields.length < maxFields}
        <div class="row">
          <select bind:value={adding} aria-label="Field to add">
            <option value="">Add a field…</option>
            {#each addableTypes(draft.fields) as t (t)}<option value={t}>{fieldTypeNames[t]}</option>{/each}
          </select>
          <button onclick={() => { draft = addField(draft, adding); adding = '' }} disabled={!adding}>Add</button>
        </div>
      {/if}
    </fieldset>
  </div>

  <div class="bar row">
    <button class="primary" onclick={() => onsave({ ...draft, name: draft.name.trim() })} disabled={busy || !dirty || !!blocked} title={blocked ?? ''}>
      {busy ? 'Saving…' : isNew ? 'Add Exercise' : 'Save'}
    </button>
    <button onclick={() => (draft = structuredClone($state.snapshot(exercise)))} disabled={busy || !dirty || isNew}>Discard Changes</button>
    <span class="muted small">{dirty && blocked ? blocked : hint}</span>
  </div>
</article>

<style>
  .form label, fieldset > label { display: flex; flex-direction: column; gap: 0.15rem; }
  .fields { align-items: flex-start; gap: 1rem; }
  fieldset { border: 0; padding: 0; margin: 0; }
  fieldset:disabled { opacity: 0.5; }
  input, select {
    font: inherit; color: inherit; background: var(--fill); border: 1px solid transparent; border-radius: 6px; padding: 0.35rem 0.5rem;
  }
  .name { font-size: 1.05rem; }
  .short { width: 9rem; }
  .invalid input { border-color: #ff9f0a; }
  label.check { flex-direction: row !important; align-items: center; gap: 0.4rem; }
  .muscles { margin-top: 0.6rem; display: flex; flex-direction: column; gap: 0.3rem; }
  .chip { border-radius: 999px; padding: 0.25rem 0.7rem; font-size: 0.9rem; }
  .type { width: 6rem; }
  .end { text-align: right; white-space: nowrap; }
  .danger { color: #ff3b30; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  button:disabled { opacity: 0.45; cursor: default; }
  .bar { position: sticky; bottom: 0; background: var(--bg); padding: 0.75rem 0; border-top: 1px solid var(--line); }
</style>
