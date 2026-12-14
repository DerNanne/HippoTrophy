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

<div class="stack">
  <div class="row stats">
    <div class="card stat"><span class="big">{totals.workouts}</span><span class="muted">workouts</span></div>
    <div class="card stat"><span class="big">{totals.sets}</span><span class="muted">sets</span></div>
    <div class="card stat"><span class="big">{totals.templates}</span><span class="muted">templates</span></div>
  </div>

  {#each graphs as graph (graph.category)}
    <ActivityGraph title={graph.category} tint={graph.tint} days={activityByDay(file, 'local', graph.category)}
      workouts={workoutsByDay(file, 'local', graph.category)} {earliest}
      bare={graph.category === 'Strength' ? bareStrengthDays(file, 'local') : undefined} />
  {/each}

  <section class="card">
    <div class="spread"><h2>Recent Workouts</h2><a class="small muted" href={href({ page: 'workouts' })}>All workouts</a></div>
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
        <li class="muted">No workouts in this backup yet.</li>
      {/each}
    </ul>
  </section>
</div>

<style>
  .stats { gap: 1rem; }
  .stat { display: flex; flex-direction: column; min-width: 9rem; }
  .big { font-size: 1.8rem; font-weight: 600; }
  .item {
    display: flex; justify-content: space-between; gap: 1rem; padding: 0.55rem 0.75rem;
    border-radius: 10px; text-decoration: none;
  }
  .item:hover { background: var(--fill); }
  section ul { margin-top: 0.5rem; }
</style>
