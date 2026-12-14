<script lang="ts">
  import type { BackupFile } from '../lib/backup'
  import { MuscleHistory, type MuscleSets } from '../lib/stats'
  import { muscleNames, type MuscleGroup } from '../lib/training'
  import { count, date } from '../lib/format'
  import { performance } from '../lib/performance'
  import { href } from '../lib/route.svelte'
  import { settings } from '../lib/settings.svelte'

  /**
   * One muscle group's history, as the app's `MuscleGroupHistoryView`: the
   * sets it got week by week, then every workout that trained it, newest
   * first, each exercise a line that opens the exercise. Every category
   * counts here, as in the app.
   */
  let { file, muscle, now }: { file: BackupFile; muscle: MuscleGroup; now: Date } = $props()

  /** Twelve weeks: a training block or two. */
  const weeksShown = 12

  const history = $derived(new MuscleHistory(file, undefined))
  const workouts = $derived(history.workouts(muscle))
  const weeks = $derived(history.weeks(muscle, weeksShown, now, 'local'))
  const highest = $derived(Math.max(1, ...weeks.map((w) => w.sets.main + w.sets.secondary)))
  const hasSecondary = $derived(weeks.some((w) => w.sets.secondary > 0))
  /** Ticks on the right: four or so round numbers. */
  const ticks = $derived.by(() => {
    const step = [1, 2, 5, 10, 20, 25, 50, 100].find((s) => highest / s <= 4) ?? 200
    return Array.from({ length: Math.floor(highest / step) + 1 }, (_, i) => i * step)
  })
  const top = $derived(Math.max(highest, ticks.at(-1)!))

  function setsText(sets: MuscleSets): string {
    if (sets.main > 0 && sets.secondary > 0) return `${count(sets.main, 'set')} · ${sets.secondary} secondary`
    if (sets.secondary > 0) return count(sets.secondary, 'secondary set')
    return count(sets.main, 'set')
  }

  function heading(workout: { name: string }, day: Date): string {
    const name = workout.name.trim()
    return name ? `${date(day)} • ${name}` : date(day)
  }

  const width = 600
  const height = 160
  const bar = width / weeksShown
</script>

<article class="stack">
  <a class="back small" href={href({ page: 'statistics' })}>← Statistics</a>
  <div class="card">
    <h2>{muscleNames[muscle]}</h2>
    {#if workouts.length}
      <h3 class="muted small label">Sets per Week</h3>
      <svg viewBox="0 0 {width + 30} {height + 22}" role="img" aria-label="Sets per week for {muscleNames[muscle]}, the last twelve weeks">
        {#each ticks as t (t)}
          <line x1="0" x2={width} y1={height - (t / top) * height} y2={height - (t / top) * height} class="grid" />
          <text x={width + 6} y={height - (t / top) * height + 4} class="tick">{t}</text>
        {/each}
        {#each weeks as week, i (week.start.getTime())}
          {@const main = (week.sets.main / top) * height}
          {@const secondary = (week.sets.secondary / top) * height}
          <g>
            <title>{date(week.start, 'short')}: {setsText(week.sets)}</title>
            {#if main > 0}<rect x={i * bar + 4} width={bar - 8} y={height - main} height={main} rx="3" class="main" />{/if}
            {#if secondary > 0}<rect x={i * bar + 4} width={bar - 8} y={height - main - secondary} height={secondary} rx="3" class="secondary" />{/if}
          </g>
          {#if (weeksShown - 1 - i) % 3 === 0}
            <text x={i * bar + bar / 2} y={height + 16} class="tick" text-anchor="middle">{date(week.start, 'short')}</text>
          {/if}
        {/each}
      </svg>
      <p class="muted small">
        The last twelve weeks, this one so far.
        {#if hasSecondary}<span class="key main-key"></span> Main <span class="key secondary-key"></span> Secondary{/if}
      </p>
    {:else}
      <p class="muted">No history yet. Workouts with an exercise filed under {muscleNames[muscle]} show up here once they are saved.</p>
    {/if}
  </div>

  {#each workouts as { workout, date: day, entries, sets } (workout.id)}
    <section class="card">
      <div class="spread">
        <a class="when" href={href({ page: 'workouts', id: workout.id })}>{heading(workout, day)}</a>
        <span class="muted small">{setsText(sets)}</span>
      </div>
      <ul class="list">
        {#each entries as logged, i (i)}
          {@const line = performance(logged.entry, settings.unit)}
          {@const targets = history.targets(logged)}
          {@const secondary = !targets.primary.includes(muscle)}
          {@const others = (secondary ? targets.primary : [...targets.primary, ...targets.secondary]).filter((m) => m !== muscle)}
          {@const note = logged.entry.notes.trim()}
          <li>
            <a class="item" href={href({ page: 'exercises', identity: logged.identity })}>
              <span class="what">
                <span>{logged.entry.exercise}</span>
                {#if line}<span class="muted">{line}</span>{:else if !note}<span class="faint">Nothing logged</span>{/if}
                {#if note}<span class="muted note">{note}</span>{/if}
                {#if secondary}
                  <span class="faint small">Secondary here{others.length ? ` · mainly ${others.map((m) => muscleNames[m]).join(' · ')}` : ''}</span>
                {:else if others.length}
                  <span class="faint small">Also {others.map((m) => muscleNames[m]).join(' · ')}</span>
                {/if}
              </span>
              <span class="chart" aria-hidden="true">↗</span>
            </a>
          </li>
        {/each}
      </ul>
    </section>
  {/each}
</article>

<style>
  .back { text-decoration: none; color: var(--muted); }
  h2 { margin: 0 0 0.5rem; }
  .label { margin: 0.5rem 0 0.25rem; font-weight: 500; }
  svg { width: 100%; max-width: 44rem; height: auto; display: block; }
  .grid { stroke: var(--line); stroke-width: 1; }
  .tick { fill: var(--muted); font-size: 11px; }
  .main { fill: var(--bars); }
  .secondary { fill: var(--bars); opacity: 0.35; }
  .key { display: inline-block; width: 0.7rem; height: 0.7rem; border-radius: 3px; background: var(--bars); vertical-align: -1px; margin-left: 0.5rem; }
  .secondary-key { opacity: 0.35; }
  .when { text-decoration: none; font-weight: 600; }
  .list { list-style: none; margin: 0.5rem 0 0; padding: 0; }
  .item { display: flex; align-items: center; gap: 0.75rem; padding: 0.45rem 0.6rem; border-radius: 10px; text-decoration: none; color: inherit; }
  .item:hover { background: var(--fill); }
  .what { flex: 1; display: flex; flex-direction: column; gap: 0.1rem; }
  .note { font-style: italic; }
  .faint { color: var(--muted); opacity: 0.7; }
  .chart { color: var(--accent-text); }
</style>
