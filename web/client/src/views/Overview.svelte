<script lang="ts">
  import type { BackupFile } from '../lib/backup'
  import { activityByDay, bareStrengthDays, workoutsByDay } from '../lib/stats'
  import { isBareStrengthTraining } from '../lib/measurements'
  import { workoutSetCount } from '../lib/training'
  import { count, date, duration } from '../lib/format'
  import { href } from '../lib/route.svelte'
  import ActivityGraph from '../components/ActivityGraph.svelte'

  let { file }: { file: BackupFile } = $props()

  /** The app's graphs: one per category, Strength and Cardio unless picked otherwise. */
  const graphs = [
    { category: 'Strength', tint: '#34c759' },
    { category: 'Cardio', tint: '#007aff' },
  ]

  /** Of any category, so both graphs go back to the same year. */
  const earliest = $derived.by(() => {
    const first = (file.workouts ?? []).map((w) => w.date).sort()[0]
    return first ? new Date(first) : undefined
  })
  const recent = $derived(
    [...(file.workouts ?? [])].sort((a, b) => b.date.localeCompare(a.date)).slice(0, 8),
  )
  const totals = $derived.by(() => {
    const workouts = file.workouts ?? []
    return {
      workouts: workouts.length,
      sets: workouts.reduce((sum, w) => sum + workoutSetCount(w), 0),
      templates: (file.templates ?? []).filter((t) => !t.deletedAt).length,
    }
  })
</script>

<div class="layout">
  <div class="stack">
    <div class="card stats">
      <span><strong>{totals.workouts}</strong> <span class="muted">{totals.workouts === 1 ? 'workout' : 'workouts'}</span></span>
      <span><strong>{totals.sets}</strong> <span class="muted">{totals.sets === 1 ? 'set' : 'sets'}</span></span>
      <span><strong>{totals.templates}</strong> <span class="muted">{totals.templates === 1 ? 'template' : 'templates'}</span></span>
    </div>

    {#each graphs as graph (graph.category)}
      <ActivityGraph title={graph.category} tint={graph.tint} days={activityByDay(file, 'local', graph.category)}
        workouts={workoutsByDay(file, 'local', graph.category)} {earliest}
        bare={graph.category === 'Strength' ? bareStrengthDays(file, 'local') : undefined} />
    {/each}
  </div>

  <section class="card">
    <div class="spread"><h3>Recent Workouts</h3><a class="small muted" href={href({ page: 'workouts' })} aria-label="All workouts">All</a></div>
    <ul class="list">
      {#each recent as workout (workout.id)}
        <li>
          <a class="item" href={href({ page: 'workouts', id: workout.id })}>
            <span>{workout.name.trim() || 'Workout'}</span>
            <span class="muted small">
              {date(workout.date)}
              · {isBareStrengthTraining(workout) ? 'no exercises logged' : count(workoutSetCount(workout), 'set')}
              {#if workout.durationSeconds}· {duration(workout.durationSeconds)}{/if}
            </span>
          </a>
        </li>
      {:else}
        <li class="muted">No workouts yet.</li>
      {/each}
    </ul>
  </section>
</div>

<style>
  /* Beside the graphs of a year, where there is room for both. */
  .layout { display: grid; grid-template-columns: minmax(0, 1fr); gap: 1rem; align-items: start; }
  @media (min-width: 1260px) { .layout { grid-template-columns: minmax(0, 1fr) 19rem; } }
  .stats { display: flex; flex-wrap: wrap; gap: 0.25rem 2.5rem; padding-block: 0.75rem; }
  .stats strong { font-size: 1.6rem; font-weight: 600; }
  @media (max-width: 480px) {
    .stats { flex-wrap: nowrap; justify-content: space-between; gap: 1rem; }
    .stats strong { display: block; line-height: 1.2; }
  }
  .item { display: flex; flex-direction: column; padding: 0.5rem 0.75rem; border-radius: 10px; text-decoration: none; }
  .item:hover { background: var(--fill); }
  section ul { margin: 0.5rem -0.75rem 0; }
</style>
