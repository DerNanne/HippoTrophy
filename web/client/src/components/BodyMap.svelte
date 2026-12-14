<script lang="ts">
  import outlines from '../../../../export/outlines.json'
  import { heatColor, type Heat } from '../lib/stats'
  import { muscleNames, type MuscleGroup } from '../lib/training'

  /**
   * The app's body outlines (`BodyOutline`, from its export),
   * front and back, each muscle in the colour of its share of the most
   * trained one.
   */
  let { heat, figure, highlighted = $bindable(), onpick }: {
    heat: Heat
    figure: 'male' | 'female'
    highlighted?: MuscleGroup
    /** A click on a muscle, for its history — as a tap in the app. */
    onpick?: (muscle: MuscleGroup) => void
  } = $props()

  const sides = $derived(outlines.figures.filter((f) => f.figure === figure))

  function describe(muscle: MuscleGroup): string {
    const sets = heat.sets.get(muscle)!
    const parts = [`${sets.main} ${sets.main === 1 ? 'set' : 'sets'}`]
    if (sets.secondary) parts.push(`${sets.secondary} along the way`)
    return `${muscleNames[muscle]}: ${parts.join(', ')}`
  }
</script>

<div class="figures">
  {#each sides as side (side.side)}
    <figure>
      <svg viewBox="0 0 {outlines.width} {outlines.height}" role="img" aria-label="{side.side === 'front' ? 'Front' : 'Back'} of the body">
        {#if side.hairBehind}<path d={side.hairBehind} class="hair" />{/if}
        {#each side.body as d, i (i)}<path {d} class="body" />{/each}
        {#each side.muscles as m, i (i)}
          {@const muscle = m.group as MuscleGroup}
          <path
            d={m.d}
            fill={heatColor(heat.share(muscle)) ?? 'var(--untrained)'}
            class="muscle"
            class:dim={highlighted && highlighted !== muscle}
            class:pickable={!!onpick}
            role="presentation"
            onclick={() => onpick?.(muscle)}
            onmouseenter={() => (highlighted = muscle)}
            onmouseleave={() => (highlighted = undefined)}
          >
            <title>{describe(muscle)}</title>
          </path>
        {/each}
        <path d={side.hair} class="hair" />
      </svg>
      <figcaption class="muted small">{side.side === 'front' ? 'Front' : 'Back'}</figcaption>
    </figure>
  {/each}
</div>

<style>
  .figures { display: flex; gap: 1rem; justify-content: center; }
  figure { margin: 0; text-align: center; flex: 1; max-width: 260px; }
  svg { width: 100%; height: auto; display: block; }
  .body { fill: var(--body); }
  .hair { fill: var(--hair); }
  .muscle { stroke: var(--card); stroke-width: 0.6; transition: opacity 0.15s; }
  .dim { opacity: 0.35; }
  .pickable { cursor: pointer; }
</style>
