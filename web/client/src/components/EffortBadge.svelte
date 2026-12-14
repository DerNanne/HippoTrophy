<script lang="ts">
  import { formatRir, readEffort, rirBand } from '../lib/effort'

  /**
   * A set's rating as the app draws it: the three-bar gauge for easy, normal
   * and hard, a number on its band's colour for reps in reserve. Unrated it
   * shows the scale's empty form; an entry that rates nothing shows nothing.
   */
  let { scale, effort, size = 17, label }: {
    scale: string
    effort: number | undefined
    size?: number
    /** Printed instead of the number: "4+" on the preset button. */
    label?: string
  } = $props()

  const read = $derived(readEffort(scale, effort))
  const level = $derived(read && 'level' in read ? read.level : undefined)
  const rir = $derived(read && 'rir' in read ? read.rir : undefined)
  const band = $derived(rir == null ? undefined : rirBand(rir))
  const heights = [5, 9, 13]
  const levelColors = ['var(--sys-green)', 'var(--sys-blue)', 'var(--sys-orange)']
  const text = $derived(level != null ? ['Easy', 'Normal', 'Hard'][level] : rir != null ? `${formatRir(rir)} reps in reserve` : 'Not rated')
</script>

{#if scale === 'levels'}
  <svg width={size} height={size} viewBox="0 0 16 16" role="img" aria-label="Effort: {text}">
    <title>{text}</title>
    {#each heights as h, i (i)}
      <rect
        x={i * 5.5 + 0.25} y={16 - h} width="3" height={h} rx="1"
        fill={level != null && i <= level ? levelColors[level] : 'var(--tertiary)'}
      />
    {/each}
  </svg>
{:else if scale === 'rir'}
  <span
    class="rir {band?.name ?? 'none'}"
    style="--h: {size}px"
    role="img"
    aria-label="Effort: {text}"
    title={text}
  >{label ?? (rir != null ? formatRir(rir) : '–')}</span>
{/if}

<style>
  svg { display: inline-block; vertical-align: middle; flex: none; }
  .rir {
    display: inline-flex; align-items: center; justify-content: center; box-sizing: border-box;
    min-width: calc(var(--h) * 1.4); height: var(--h); padding: 0 calc(var(--h) * 0.3);
    border-radius: calc(var(--h) * 0.3); font-size: calc(var(--h) * 0.7); font-weight: 600;
    font-variant-numeric: tabular-nums; line-height: 1; vertical-align: middle; flex: none;
    color: #fff;
  }
  .none { color: var(--tertiary); box-shadow: inset 0 0 0 1px var(--tertiary); }
  .failure { background: var(--sys-purple); }
  .half { background: var(--sys-red); }
  .one { background: var(--sys-orange); color: rgba(0, 0, 0, 0.8); }
  .two { background: var(--sys-yellow); color: rgba(0, 0, 0, 0.8); }
  .three { background: var(--sys-green); color: rgba(0, 0, 0, 0.8); }
  .four { background: var(--sys-blue); }
</style>
