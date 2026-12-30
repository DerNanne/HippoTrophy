<script lang="ts">
  import type { Snippet } from 'svelte'
  import type { ExerciseRecord } from '../lib/backup'
  import type { Loaded } from '../lib/load'
  import { pictogram } from '../lib/pictograms'
  import { settings } from '../lib/settings.svelte'
  import { category } from '../lib/training'
  import ExerciseTile from './ExerciseTile.svelte'

  /**
   * An exercise in a template or a workout: a card with the exercise's
   * picture in its first line, unless the settings hide the pictures. A click shows
   * the picture large, over the page, until the next one.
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

  const id = $props.id()
  const picture = $derived({
    name, catalogKey, framing: exercise?.photoFraming, category: category(exercise?.category),
    photo: exercise?.photo != null ? photoAddress(exercise.photo) : undefined,
  })
  /** Not only an initial, which larger says no more. */
  const drawn = $derived(picture.photo != null || (catalogKey != null && pictogram(catalogKey) != null))
</script>

<div class="frame">
  <section class="card">
    <div class="head">
      {#if settings.pictures === 'show'}
        {#if drawn}
          <button class="picture" popovertarget={id} aria-label="Enlarge the picture of {name}" title="Enlarge"><ExerciseTile {...picture} width="fill" /></button>
          <div {id} class="large" popover>
            <button popovertarget={id} popovertargetaction="hide" aria-label="Close the picture of {name}"><ExerciseTile {...picture} width="fill" /></button>
            <p>{name}</p>
          </div>
        {:else}
          <span class="picture"><ExerciseTile {...picture} width="fill" /></span>
        {/if}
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
  .picture, .large button { display: block; padding: 0; background: none; }
  button.picture { cursor: zoom-in; }
  .large {
    width: min(36rem, 100vw - 2rem); padding: 0.75rem; border: 0; border-radius: 16px;
    background: var(--raised); color: var(--text); box-shadow: 0 18px 50px rgb(0 0 0 / 0.35);
  }
  .large::backdrop { background: rgb(0 0 0 / 0.5); }
  .large button { width: 100%; cursor: zoom-out; }
  .large p { margin: 0.6rem 0 0; text-align: center; font-weight: 600; }
  @container (min-width: 24rem) { .picture { width: 90px; } }
</style>
