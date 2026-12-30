<script lang="ts">
  import type { ExerciseRecord } from '../lib/backup'
  import type { SyncEntry } from '../lib/sync'
  import { addSet, canChangeSets, removeSet, setDone, setValue } from '../lib/editing'
  import { scaleNames } from '../lib/effort'
  import { settings } from '../lib/settings.svelte'
  import { category } from '../lib/training'
  import EffortPicker from './EffortPicker.svelte'
  import ExerciseTile from './ExerciseTile.svelte'
  import { setEffort, setEffortScale } from '../lib/editing'
  import ValueInput from './ValueInput.svelte'

  let {
    entry, exercise, photo, superset, first, last, logging = false, onchange, onmove, onremove,
  }: {
    entry: SyncEntry
    /** In a trained workout: each set is done or not, and a new one is done. */
    logging?: boolean
    exercise: ExerciseRecord | undefined
    /** The address of the exercise's photo. */
    photo?: string
    /** "A" or "B" in a superset. */
    superset?: string
    first: boolean
    last: boolean
    onchange: (entry: SyncEntry) => void
    onmove: (direction: -1 | 1) => void
    onremove: () => void
  } = $props()

  const modes: Record<string, string> = { bilateral: 'Bilateral', oneSided: 'Unilateral', perSide: 'L/R' }

  /** A set's number among its side's, as the app counts them. */
  const numbers = $derived.by(() => {
    const next = new Map<string, number>()
    return entry.sets.map((set) => {
      const n = (next.get(set.side) ?? 0) + 1
      next.set(set.side, n)
      return `${set.side === 'left' ? 'L' : set.side === 'right' ? 'R' : ''}${n}`
    })
  })
</script>

<section class="card entry">
  <div class="spread head">
    {#if settings.pictures === 'show'}
      <ExerciseTile
        catalogKey={entry.catalogKey}
        {photo}
        framing={exercise?.photoFraming}
        name={entry.exercise}
        category={category(exercise?.category)}
        width={60}
      />
    {/if}
    <h3>
      <span>
        {#if superset}<span class="badge" title="Superset">{superset}</span>{/if}
        {entry.exercise}
      </span>
      <span class="muted small">{modes[entry.mode] ?? entry.mode}</span>
    </h3>
    <div class="row buttons">
      <button onclick={() => onmove(-1)} disabled={first} aria-label="Move up" title={superset ? 'Moves the superset' : 'Move up'}>↑</button>
      <button onclick={() => onmove(1)} disabled={last} aria-label="Move down" title={superset ? 'Moves the superset' : 'Move down'}>↓</button>
      <button onclick={onremove} aria-label="Remove {entry.exercise}" title="Remove from the template">✕</button>
    </div>
  </div>
  {#if !exercise}
    <p class="warning small">⚠️ This exercise is no longer in your list. Its sets can be changed, new ones copy the last.</p>
  {/if}

  <div class="texts">
    <label>
      <span class="muted small">Notes</span>
      <textarea rows="1" value={entry.notes} oninput={(e) => onchange({ ...entry, notes: e.currentTarget.value })}></textarea>
    </label>
    <label>
      <span class="muted small">Instructions</span>
      <textarea rows="1" value={entry.instructions} oninput={(e) => onchange({ ...entry, instructions: e.currentTarget.value })}></textarea>
    </label>
  </div>

  <label class="scale">
    <span class="muted small">Effort</span>
    <select value={entry.effortScale} onchange={(e) => onchange(setEffortScale(entry, e.currentTarget.value))}>
      {#each Object.entries(scaleNames) as [key, name] (key)}<option value={key}>{name}</option>{/each}
    </select>
  </label>

  {#if entry.sets.length}
    <table>
      <tbody>
        {#each entry.sets as set, s (s)}
          <tr>
            <td class="num">{numbers[s]}</td>
            <td>
              {#each set.values as value, v (v)}
                <ValueInput {value} onvalue={(parsed) => onchange(setValue(entry, s, v, parsed))} />
              {/each}
            </td>
            {#if entry.effortScale !== 'off'}
              <td class="effort">
                <EffortPicker scale={entry.effortScale} effort={set.effort} onpick={(effort) => onchange(setEffort(entry, s, effort))} />
              </td>
            {/if}
            {#if logging}
              <td class="done">
                <label title="Done: counts as trained">
                  <input type="checkbox" checked={set.done} onchange={(e) => onchange(setDone(entry, s, e.currentTarget.checked))} />
                  <span class="muted small">done</span>
                </label>
              </td>
            {/if}
            <td class="end">
              {#if canChangeSets(entry)}
                <button onclick={() => onchange(removeSet(entry, s))} aria-label="Remove set {numbers[s]}" title="Remove set">✕</button>
              {/if}
            </td>
          </tr>
        {/each}
      </tbody>
    </table>
  {/if}
  {#if canChangeSets(entry)}
    <button class="add" onclick={() => onchange(addSet(entry, exercise, logging))}>
      {entry.mode === 'perSide' ? 'Add Set on Each Side' : 'Add Set'}
    </button>
  {:else}
    <p class="muted small">The sets of a superset take turns with its partner's; add or remove them on the iPhone.</p>
  {/if}
</section>

<style>
  .entry { display: flex; flex-direction: column; gap: 0.6rem; }
  .head { align-items: center; gap: 0.75rem; }
  /* The mode goes below a name that needs the line for itself. */
  h3 { flex: 1; min-width: 0; display: flex; flex-wrap: wrap; align-items: baseline; gap: 0 0.5rem; overflow-wrap: anywhere; }
  .buttons { flex: none; flex-wrap: nowrap; }
  .badge {
    display: inline-block; min-width: 1.4rem; text-align: center; border-radius: 6px;
    background: var(--fill); font-size: 0.8rem; padding: 0 0.3rem;
  }
  .texts { display: grid; grid-template-columns: 1fr 1fr; gap: 0.75rem; }
  .texts label { display: flex; flex-direction: column; gap: 0.15rem; }
  textarea {
    font: inherit; color: inherit; background: var(--fill); border: 0; border-radius: 6px;
    padding: 0.3rem 0.5rem; resize: vertical; field-sizing: content; min-height: 2rem;
  }
  .num { width: 3rem; color: var(--muted); font-variant-numeric: tabular-nums; vertical-align: bottom; }
  .done { vertical-align: bottom; white-space: nowrap; width: 4.5rem; }
  .done label { display: inline-flex; gap: 0.3rem; align-items: center; }
  .end { text-align: right; vertical-align: bottom; width: 2.5rem; }
  .scale { display: flex; gap: 0.5rem; align-items: center; align-self: flex-start; }
  .effort { vertical-align: bottom; }
  .add { align-self: flex-start; }
  .warning { margin: 0; }
  @media (max-width: 760px) { .texts { grid-template-columns: 1fr; } }
</style>
