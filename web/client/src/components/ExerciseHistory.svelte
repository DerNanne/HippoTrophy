<script lang="ts">
  import type { SetRecord } from '../lib/backup'
  import { explanation, metricNames, modeBadges, recordText, type Metric, type Progress } from '../lib/stats'
  import { counts, type Logged } from '../lib/training'
  import { date, number, sideLabel, time, value } from '../lib/format'
  import { href } from '../lib/route.svelte'
  import { settings } from '../lib/settings.svelte'
  import ProgressChart from './ProgressChart.svelte'
  import EffortBadge from './EffortBadge.svelte'

  /**
   * An exercise's history as the app's `ExerciseHistoryView`: the personal
   * records, the progress graph in the number last picked, then every
   * workout it was in, newest first, with the sets that were done. "Per Side"
   * adds what one side moved to a shared weight, where both kinds were logged.
   */
  let { entries, progress }: { entries: Logged[]; progress: Progress } = $props()

  /** Kept for every exercise, as the app keeps it; one that cannot show it falls back to its first. */
  let preferred = $state<Metric>('estimatedMax')
  const metric = $derived(progress.metrics.includes(preferred) ? preferred : progress.metrics[0])
  const records = $derived(progress.records)
  const recordSets = $derived(new Set(records.map((r) => r.set.source).filter((s): s is SetRecord => s != null)))
  /** Off on every exercise opened: halving fits a barbell and not dumbbells, a judgement per exercise. */
  let perSide = $state(false)
  $effect(() => {
    void entries
    perSide = false
  })

  /** A set's number among its side's, as the app counts them. */
  function numbered(sets: SetRecord[]) {
    const next = new Map<string, number>()
    return sets.map((set) => {
      const n = (next.get(set.side) ?? 0) + 1
      next.set(set.side, n)
      return { set, n }
    })
  }

  /** The values as the row shows them; a shared weight with what one side moved, while Per Side is on. */
  function values(set: SetRecord, mode: string) {
    return set.values
      .map((v) => {
        let text = value(v, settings.unit)
        if (perSide && mode === 'bilateral' && v.type === 'weight' && v.number != null) {
          text = `${text} (${number((settings.unit === 'kg' ? v.number : v.number / 0.45359237) / 2, settings.unit === 'kg' ? 2 : 1)}/side)`
        }
        return { label: v.label, text }
      })
      .filter((v) => v.text !== '')
  }

  function heading({ workout, date: day }: Logged): string {
    const name = workout.name.trim()
    const when = `${date(day)}, ${time(day)}`
    return name ? `${when} • ${name}` : when
  }

</script>

{#if records.length}
  <section class="card">
    {#each records as record, i (i)}
      <div class="record">
        <strong>PR</strong> <span aria-hidden="true">🏆</span>
        {#if record.side !== 'both'}<span class="muted">{record.side === 'left' ? 'Left' : 'Right'}</span>
        {:else if records.length > 1}<span class="badge">{modeBadges[record.mode]}</span>{/if}
        <span class="spacer"></span>
        <strong class="num">{recordText(record, settings.unit)}</strong>
        <span class="muted">{date(record.date, 'short')}</span>
      </div>
    {/each}
  </section>
{/if}

{#if metric}
  <section class="card">
    <div class="spread">
      <h3>Progress</h3>
      <span class="row">
        {#if progress.canCompareSides}
          <button aria-pressed={perSide} onclick={() => (perSide = !perSide)} title="Adds what one side moved to a shared weight">Per Side</button>
        {/if}
        {#if progress.metrics.length > 1}
          <select bind:value={preferred} aria-label="Number to follow">
            {#each progress.metrics as m (m)}<option value={m}>{metricNames[m]}</option>{/each}
          </select>
        {/if}
      </span>
    </div>
    <ProgressChart points={progress.points(metric)} {metric} unit={settings.unit} />
    <p class="muted small">{explanation(metric, progress.countsAssistance)}</p>
  </section>
{:else if progress.canCompareSides}
  <div class="row"><button aria-pressed={perSide} onclick={() => (perSide = !perSide)}>Per Side</button></div>
{/if}

{#each entries as logged, i (i)}
  {@const { entry, workout } = logged}
  {@const done = numbered(entry.sets).filter(({ set }) => counts(set))}
  {@const place = [workout.gym, entry.machine].filter(Boolean).join(' · ')}
  <section class="card">
    <div class="row head">
      <a class="when" href={href({ page: 'workouts', id: workout.id })}>{heading(logged)}</a>
      {#if entry.mode !== 'bilateral' && modeBadges[entry.mode]}<span class="badge">{modeBadges[entry.mode]}</span>{/if}
      {#if entry.assistance && entry.assistance !== 'unassisted'}<span class="badge">Assisted</span>{/if}
    </div>
    {#if place}<p class="muted small">{place}</p>{/if}
    {#if entry.instructions?.trim()}<p class="muted small texts">{entry.instructions}</p>{/if}
    {#if entry.notes.trim()}<p class="texts note">{entry.notes}</p>{/if}
    {#if !done.length}
      <p class="faint">Nothing logged</p>
    {:else}
      <table>
        <tbody>
          {#each done as { set, n }, k (k)}
            <tr>
              <td class="n">{#if entry.sets.length > 1}{sideLabel(set)}{n}{/if}{#if recordSets.has(set)} <span title="Personal record">🏆</span>{/if}</td>
              <td>
                {#each values(set, entry.mode) as v, j (j)}<span class="value" title={v.label}>{v.text}</span>{/each}
              </td>
              <td class="effort"><EffortBadge scale={entry.effortScale} effort={set.effort} /></td>
            </tr>
          {/each}
        </tbody>
      </table>
    {/if}
  </section>
{/each}

<style>
  .record { display: flex; align-items: baseline; gap: 0.5rem; padding: 0.2rem 0; white-space: nowrap; }
  .spacer { flex: 1; }
  .num { font-variant-numeric: tabular-nums; }
  .badge { font-size: 0.75rem; padding: 0.1rem 0.5rem; border-radius: 999px; background: color-mix(in srgb, var(--bars) 18%, transparent); color: var(--bars); }
  h3 { margin: 0; }
  select { font: inherit; color: inherit; background: var(--fill); border: 0; border-radius: 8px; padding: 0.35rem 0.5rem; }
  .head { align-items: center; gap: 0.5rem; }
  .when { font-weight: 600; text-decoration: none; }
  .when:hover { text-decoration: underline; }
  p { margin: 0.25rem 0 0; }
  .texts { white-space: pre-wrap; }
  .note { font-style: italic; }
  .faint { color: var(--muted); opacity: 0.7; }
  table { margin-top: 0.5rem; }
  .n { width: 3.5rem; color: var(--muted); font-variant-numeric: tabular-nums; white-space: nowrap; }
  .value { margin-right: 1rem; font-variant-numeric: tabular-nums; }
  .effort { text-align: right; }
</style>
