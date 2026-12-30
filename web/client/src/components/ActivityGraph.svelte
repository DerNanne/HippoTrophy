<script lang="ts">
  import { addDays, dayKey, startOfWeek } from '../lib/calendar'
  import { activityYears, quartileLevel, type ActivityColumns } from '../lib/stats'
  import { isBareStrengthTraining } from '../lib/measurements'
  import { workoutSetCount } from '../lib/training'
  import { href } from '../lib/route.svelte'
  import { count, date, time } from '../lib/format'
  import type { WorkoutRecord } from '../lib/backup'

  /**
   * Training by day, a column a week from Monday, shaded against the busiest
   * day the way the app's activity graph is (`ActivityGrid`): the last year,
   * or every calendar year since the first workout on one scale
   * (`ActivityYears`). A day in `bare` was trained without anybody knowing the
   * sets: the lightest shade, and its workouts are counted instead. A click
   * on a day lists its workouts.
   */
  let { days, bare = new Map(), workouts, earliest, tint, title, weeks = 53 }: {
    days: Map<string, number>; bare?: Map<string, number>; workouts: Map<string, WorkoutRecord[]>
    earliest: Date | undefined; tint: string; title: string; weeks?: number
  } = $props()

  const cell = 13
  const gap = 3
  const left = 28
  const top = 16
  /** For a month's name over the last column. */
  const right = 10

  const today = new Date()
  let allYears = $state(false)
  let selected = $state<string>()

  const lastYear = $derived.by((): ActivityColumns => {
    const first = addDays(startOfWeek(today, 'local'), -7 * (weeks - 1), 'local')
    const columns = Array.from({ length: weeks }, (_, w) =>
      Array.from({ length: 7 }, (_, d) => addDays(first, w * 7 + d, 'local')),
    )
    let lastMonth = -1
    let lastLabelAt = -10
    const months = columns.flatMap((column, w) => {
      const month = column[0]!.getMonth()
      if (month === lastMonth) return []
      lastMonth = month
      if (w - lastLabelAt < 3) return []
      lastLabelAt = w
      return [{ column: w, first: column[0]! }]
    })
    return { columns, months }
  })
  const years = $derived(activityYears(earliest, today, 'local'))
  const shown = $derived<(ActivityColumns & { year?: number })[]>(allYears ? years : [lastYear])
  const highest = $derived(Math.max(0, ...shown.flatMap(keys).map((key) => days.get(key) ?? 0)))

  function keys(grid: ActivityColumns): string[] {
    return grid.columns.flat().flatMap((day) => (day ? [dayKey(day, 'local')] : []))
  }

  function summary(grid: ActivityColumns): string {
    const trained = keys(grid).filter((key) => (days.get(key) ?? 0) > 0 || (bare.get(key) ?? 0) > 0)
    const sets = trained.reduce((sum, key) => sum + (days.get(key) ?? 0), 0)
    if (trained.length === 0) return 'nothing logged'
    return sets === 0 ? count(trained.length, 'day') : `${count(sets, 'set')} on ${count(trained.length, 'day')}`
  }

  function dayText(key: string): string {
    const sets = days.get(key) ?? 0
    const unknown = bare.get(key) ?? 0
    return sets > 0 ? count(sets, 'set') : unknown > 0 ? count(unknown, 'workout') : 'no sets'
  }

  function select(key: string) {
    selected = selected === key ? undefined : key
  }

  /** Where the last year does not fit, its latest weeks are in sight. A calendar year starts with January. */
  function latest(node: HTMLElement, isLastYear: boolean) {
    if (isLastYear) node.scrollLeft = node.scrollWidth
  }

  const opacity = [0, 0.25, 0.45, 0.7, 1]
  const height = top + 7 * (cell + gap)
  const todayKey = dayKey(today, 'local')
</script>

{#snippet cells(grid: ActivityColumns & { year?: number }, label: string)}
  {@const width = left + grid.columns.length * (cell + gap) + right}
  <div class="scroll" use:latest={!grid.year}>
    <svg viewBox="0 0 {width} {height}" style:min-width="{width}px" role="group" aria-label={label}>
      {#each grid.months as month (month.column)}
        <text x={left + month.column * (cell + gap)} y="10" class="label">{month.first.toLocaleDateString(undefined, { month: 'short' })}</text>
      {/each}
      {#each ['Mon', 'Wed', 'Fri'] as name, i (name)}
        <text x="0" y={top + (i * 2) * (cell + gap) + cell - 2} class="label">{name}</text>
      {/each}
      {#each grid.columns as column, w (w)}
        {#each column as day, d (d)}
          {#if day}
            {@const key = dayKey(day, 'local')}
            {@const trained = workouts.has(key)}
            {@const level = Math.max(quartileLevel(days.get(key) ?? 0, highest), bare.has(key) ? 1 : 0)}
            <!-- svelte-ignore a11y_no_noninteractive_tabindex -->
            <rect
              x={left + w * (cell + gap)}
              y={top + d * (cell + gap)}
              width={cell}
              height={cell}
              rx="3"
              fill={level > 0 ? tint : 'var(--fill)'}
              fill-opacity={level > 0 ? opacity[level] : 1}
              opacity={key > todayKey ? 0.35 : 1}
              class:trained
              class:selected={key === selected}
              role={trained ? 'button' : undefined}
              tabindex={trained ? 0 : undefined}
              aria-label={trained ? `${date(day)}: ${dayText(key)}` : undefined}
              aria-pressed={trained ? key === selected : undefined}
              onclick={trained ? () => select(key) : undefined}
              onkeydown={trained ? (e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); select(key) } } : undefined}
            >
              <title>{date(day)}: {dayText(key)}</title>
            </rect>
          {/if}
        {/each}
      {/each}
    </svg>
  </div>
{/snippet}

<figure class="card">
  <figcaption class="spread">
    <h3>{title}</h3>
    <span class="muted small">
      {#if !allYears}{summary(lastYear)} in the last year{/if}
    </span>
    <button class="small" aria-pressed={allYears} onclick={() => { allYears = !allYears; selected = undefined }}>All Years</button>
  </figcaption>
  {#each shown as grid (grid.year ?? 'last')}
    {#if grid.year}
      <p class="year"><strong>{grid.year}</strong> <span class="muted small">· {summary(grid)}</span></p>
    {/if}
    {@render cells(grid, `${title}: sets per day ${grid.year ? `in ${grid.year}` : 'over the last year'}`)}
    {#if selected && keys(grid).includes(selected)}
      <div class="day">
        <p class="small"><strong>{date(workouts.get(selected)?.[0]?.date ?? selected)}</strong> <span class="muted">· {dayText(selected)}</span></p>
        <ul class="list">
          {#each workouts.get(selected) ?? [] as workout (workout.id)}
            <li>
              <a class="item" href={href({ page: 'workouts', id: workout.id })}>
                <span>{workout.name.trim() || 'Workout'}</span>
                <span class="muted small">
                  {time(workout.date)} · {isBareStrengthTraining(workout) ? 'no exercises logged' : count(workoutSetCount(workout), 'set')}
                </span>
              </a>
            </li>
          {/each}
        </ul>
      </div>
    {/if}
  {/each}
</figure>

<style>
  figure { margin: 0; }
  figcaption { margin-bottom: 0.5rem; }
  figcaption span { margin-left: auto; text-align: right; }
  figcaption button { flex: none; }
  figcaption button[aria-pressed='false'] { background: none; color: var(--muted); }
  figcaption button[aria-pressed='false']:hover { color: var(--text); }
  .year { margin: 1rem 0 0.25rem; }
  .scroll { overflow-x: auto; }
  /* As wide as the card; where that is too narrow to tell the days apart, it scrolls. */
  svg { display: block; width: 100%; height: auto; }
  .label { font-size: 10px; fill: var(--muted); }
  .trained { cursor: pointer; }
  rect:focus-visible { outline: none; stroke: var(--accent); stroke-width: 2; }
  .selected { stroke: var(--text); stroke-width: 2; }
  .day { margin-top: 0.75rem; }
  .day p { margin: 0 0 0.25rem; }
  .item {
    display: flex; justify-content: space-between; gap: 1rem; padding: 0.55rem 0.75rem;
    border-radius: 10px; text-decoration: none;
  }
  .item:hover { background: var(--fill); }
</style>
