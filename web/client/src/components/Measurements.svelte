<script lang="ts">
  import type { WorkoutRecord } from '../lib/backup'
  import { courseLines, courseMarks, courseRange, energyText } from '../lib/measurements'
  import { settings, save } from '../lib/settings.svelte'

  /** The heart rate with its course and the calories, as the app's workout page has them. */
  let { workout }: { workout: WorkoutRecord } = $props()

  const heartRate = $derived(workout.heartRate)
  const energy = $derived(workout.energy)

  /** The room there is: a wider page draws a wider course, a narrow one the same smaller. */
  let room = $state(0)
  const width = $derived(Math.max(640, room))
  const height = 150
  const right = 34
  const bottom = 18
  const top = 6

  const curve = $derived.by(() => {
    if (!heartRate) return undefined
    const lines = courseLines(heartRate)
    const length = Math.max(lines.at(-1)?.at(-1)?.minute ?? 1, 1)
    const { low, high } = courseRange(heartRate)
    const x = (minute: number) => (minute / length) * (width - right)
    const y = (bpm: number) => top + ((high - bpm) / (high - low)) * (height - top - bottom)
    const step = [10, 20, 50].find((s) => (high - low) / s <= 4) ?? 100
    const first = Math.ceil(low / step) * step
    return {
      paths: lines.map((line) => line.map((p, i) => `${i ? 'L' : 'M'}${x(p.minute).toFixed(1)} ${y(p.bpm).toFixed(1)}`).join('')),
      levels: Array.from({ length: Math.floor((high - first) / step) + 1 }, (_, i) => first + i * step).map((bpm) => ({ bpm, y: y(bpm) })),
      marks: courseMarks(length).map((minute) => ({ minute, x: x(minute) })),
    }
  })

  function toggleCalories() {
    settings.calories = settings.calories === 'show' ? 'hide' : 'show'
    save('calories')
  }
</script>

{#if heartRate || energy}
  <section class="card">
    <div class="spread">
      <h3>{heartRate ? 'Heart Rate' : 'Calories'}</h3>
      {#if energy}
        <button class="small" onclick={toggleCalories}>{settings.calories === 'show' ? 'Hide Calories' : 'Show Calories'}</button>
      {/if}
    </div>
    {#if heartRate && curve}
      <p class="line"><span class="heart" aria-hidden="true">♥</span> Ø {heartRate.average} · Max {heartRate.maximum} bpm</p>
      <div class="course" bind:clientWidth={room}>
        <svg viewBox="0 0 {width} {height}" role="img" aria-label="Heart rate over the workout">
          {#each curve.levels as level (level.bpm)}
            <line x1="0" x2={width - right} y1={level.y} y2={level.y} class="grid" />
            <text x={width - right + 6} y={level.y + 3.5}>{level.bpm}</text>
          {/each}
          {#each curve.marks as mark (mark.minute)}
            <text x={mark.x} y={height - 4}>{mark.minute === 0 ? '0 min' : mark.minute}</text>
          {/each}
          {#each curve.paths as path, i (i)}
            <path d={path} />
          {/each}
        </svg>
      </div>
    {/if}
    {#if energy && settings.calories === 'show'}<p class="line">🔥 {energyText(energy)}</p>{/if}
  </section>
{/if}

<style>
  .line { margin: 0.5rem 0 0; font-variant-numeric: tabular-nums; }
  .heart { color: var(--sys-red); }
  .course { margin-top: 0.5rem; }
  svg { display: block; width: 100%; height: auto; }
  .grid { stroke: var(--line); }
  text { font-size: 10px; fill: var(--muted); font-variant-numeric: tabular-nums; }
  path { fill: none; stroke: var(--sys-red); stroke-width: 1.5; stroke-linejoin: round; stroke-linecap: round; }
</style>
