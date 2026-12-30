<script lang="ts">
  import type { Snippet } from 'svelte'
  import type { ExerciseRecord } from '../lib/backup'
  import type { Loaded } from '../lib/load'
  import { settings } from '../lib/settings.svelte'
  import { category } from '../lib/training'
  import ExerciseTile from './ExerciseTile.svelte'

  /**
   * An exercise in a template or a workout: a card with the exercise's
   * picture in its first line, unless the settings hide the pictures.
   */
  let { name, catalogKey, exercise, photoAddress, head, children }: {
    /** As the entry has them: they stay when the exercise is gone from the list. */
    name: string
    catalogKey?: string
    exercise: ExerciseRecord | undefined
    photoAddress: Loaded['photoAddress']
    /** The card's first line. */
    head: Snippet
    children: Snippet
  } = $props()
</script>

<div class="frame">
  <section class="card">
    <div class="head">
      {#if settings.pictures === 'show'}
        <span class="picture">
          <ExerciseTile
            {catalogKey}
            {name}
            category={category(exercise?.category)}
            photo={exercise?.photo != null ? photoAddress(exercise.photo) : undefined}
            framing={exercise?.photoFraming}
            width="fill"
          />
        </span>
      {/if}
      {@render head()}
    </div>
    {@render children()}
  </section>
</div>

<style>
  /* A grid, so that the card is as tall as the others in its row. */
  .frame { container-type: inline-size; display: grid; }
  .card { display: flex; flex-direction: column; gap: 0.6rem; min-width: 0; }
  .head { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; }
  .picture { flex: none; width: 60px; }
  @container (min-width: 24rem) { .picture { width: 90px; } }
</style>
