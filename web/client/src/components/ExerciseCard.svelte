<script lang="ts">
  import type { Snippet } from 'svelte'
  import type { ExerciseRecord } from '../lib/backup'
  import type { Loaded } from '../lib/load'
  import { settings } from '../lib/settings.svelte'
  import { category } from '../lib/training'
  import ExerciseTile from './ExerciseTile.svelte'

  /**
   * An exercise in a template or a workout: a card with the exercise's
   * picture, large beside it where there is room and small in its first line
   * where there is not. The settings can hide the pictures.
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

  const pictures = $derived(settings.pictures === 'show')
  const picture = $derived({
    name, catalogKey, framing: exercise?.photoFraming, category: category(exercise?.category),
    photo: exercise?.photo != null ? photoAddress(exercise.photo) : undefined,
  })
</script>

<div class="frame">
  <div class="entry" class:pictures>
    {#if pictures}<div class="beside"><ExerciseTile {...picture} width="fill" /></div>{/if}
    <section class="card">
      <div class="head">
        {#if pictures}<span class="small-one"><ExerciseTile {...picture} width={60} /></span>{/if}
        {@render head()}
      </div>
      {@render children()}
    </section>
  </div>
</div>

<style>
  .frame { container-type: inline-size; }
  .card { display: flex; flex-direction: column; gap: 0.6rem; min-width: 0; }
  .head { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; }
  .small-one { display: flex; }
  .beside { display: none; }
  @container (min-width: 48rem) {
    .pictures { display: grid; grid-template-columns: clamp(13rem, 25cqw, 22rem) minmax(0, 1fr); gap: 1rem; }
    /* The card is at least as tall as the picture. */
    .beside { display: block; align-self: start; }
    .small-one { display: none; }
  }
</style>
