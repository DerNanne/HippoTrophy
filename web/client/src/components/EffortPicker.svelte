<script lang="ts">
  import { choices, formatRir, readEffort, rirBand, rirBands, rirRange } from '../lib/effort'
  import EffortBadge from './EffortBadge.svelte'

  /** The ratings an entry's scale offers, in a row, and a way to take one back off. */
  let { scale, effort, onpick }: {
    scale: string
    effort: number | undefined
    onpick: (effort: number | undefined) => void
  } = $props()

  const read = $derived(readEffort(scale, effort))
  const rir = $derived(read && 'rir' in read ? read.rir : undefined)

  function step(by: number) {
    const next = Math.min(rirRange.max, Math.max(rirRange.min, (rir ?? 0) + by))
    onpick(next)
  }
</script>

<div class="picker" role="group" aria-label="Effort">
  {#if scale === 'levels'}
    {#each choices('levels') as c (c.value)}
      <button class="choice" class:on={effort === c.value} onclick={() => onpick(c.value)} title={c.label} aria-label={c.label} aria-pressed={effort === c.value}>
        <EffortBadge {scale} effort={c.value} size={20} />
      </button>
    {/each}
  {:else if scale === 'rir'}
    {#each rirBands as b (b.name)}
      <button class="choice" class:on={rir === b.preset} onclick={() => onpick(b.preset)} title={b.meaning} aria-label="{b.label} reps in reserve" aria-pressed={rir === b.preset}>
        <EffortBadge {scale} effort={b.preset} label={b.label} size={20} />
      </button>
    {/each}
    <span class="stepper">
      <button onclick={() => step(-rirRange.step)} disabled={rir == null || rir <= rirRange.min} aria-label="Half a rep less" title="Half a rep less">−</button>
      <button onclick={() => step(rirRange.step)} disabled={rir != null && rir >= rirRange.max} aria-label="Half a rep more" title="Half a rep more">+</button>
    </span>
    {#if rir != null && !rirBands.some((b) => b.preset === rir)}
      <span class="muted small" title={rirBand(rir).meaning}>RIR {formatRir(rir)}</span>
    {/if}
  {/if}
  <button class="clear" onclick={() => onpick(undefined)} disabled={effort == null} aria-label="Clear effort" title="Clear effort">✕</button>
</div>

<style>
  .picker { display: inline-flex; align-items: center; gap: 0.2rem; flex-wrap: wrap; }
  .choice { padding: 0.2rem; background: none; border-radius: 9px; box-shadow: inset 0 0 0 2px transparent; }
  .choice.on { box-shadow: inset 0 0 0 2px var(--text); }
  .stepper { display: inline-flex; gap: 0.15rem; margin-left: 0.2rem; }
  .stepper button, .clear { padding: 0 0.45rem; line-height: 1.5; }
  .clear { margin-left: 0.2rem; color: var(--muted); }
</style>
