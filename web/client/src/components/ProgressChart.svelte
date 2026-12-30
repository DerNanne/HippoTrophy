<script lang="ts">
  import { metricText, sourceText, type Metric, type Point } from '../lib/stats'
  import { date } from '../lib/format'
  import type { Unit } from '../lib/format'

  /**
   * One metric of one exercise over time, as the app's `ExerciseProgressChart`:
   * a line for the shared sets, or one each for left and right in an L/R log;
   * a point's shape says whether its weight is shared or one side's, once
   * both are there. Above it, the newest workout's value and the set it comes
   * from — or the one clicked, which stays picked.
   */
  let { points, metric, unit }: { points: Point[]; metric: Metric; unit: Unit } = $props()

  /** The room there is: a wider page draws a wider chart, a narrow one the same chart smaller. */
  let room = $state(0)
  const width = $derived(Math.max(760, room))
  const height = 300
  const pad = { left: 16, right: 64, top: 30, bottom: 32 }
  /** The app's colours: its accent (iOS blue) for both sides, purple and orange for left and right. */
  const colors = { both: 'var(--bars)', left: '#af52de', right: '#ff9500' } as const
  const names = { both: 'Both', left: 'Left', right: 'Right' } as const
  const isWeight = $derived(metric !== 'mostReps')
  const plotted = (v: number) => (isWeight && unit === 'lb' ? v / 0.45359237 : v)

  /** Round steps for an axis: 1, 2 or 5 times a power of ten; reps whole. */
  function ticks(low: number, high: number, count = 4): number[] {
    if (low === high) {
      const margin = Math.max(Math.abs(high) * 0.1, 1)
      low = low >= 0 ? Math.max(0, low - margin) : low - margin
      high = high + margin
    }
    const raw = (high - low) / count
    const power = 10 ** Math.floor(Math.log10(raw))
    let step = [1, 2, 5, 10].map((m) => m * power).find((s) => s >= raw)!
    if (!isWeight) step = Math.max(1, step)
    const first = Math.floor(low / step)
    const last = Math.ceil(high / step)
    return Array.from({ length: last - first + 1 }, (_, i) => (first + i) * step)
  }

  const severalShapes = $derived(new Set(points.map((p) => p.mode !== 'bilateral')).size > 1)

  const chart = $derived.by(() => {
    const times = points.map((p) => p.date.getTime())
    let start = Math.min(...times)
    let end = Math.max(...times)
    // Within a week, a week around them, so the axis counts days.
    const week = 7 * 86_400_000
    if (end - start < week) {
      const middle = (start + end) / 2
      start = middle - week / 2
      end = middle + week / 2
    }
    const values = points.map((p) => plotted(p.value))
    const yTicks = ticks(Math.min(...values), Math.max(...values))
    const yLow = yTicks[0]!
    const yHigh = yTicks.at(-1)!
    const x = (t: number) => pad.left + ((t - start) / (end - start)) * (width - pad.left - pad.right)
    const y = (v: number) => height - pad.bottom - ((plotted(v) - yLow) / (yHigh - yLow || 1)) * (height - pad.top - pad.bottom)
    const yTick = (v: number) => height - pad.bottom - ((v - yLow) / (yHigh - yLow || 1)) * (height - pad.top - pad.bottom)
    const lines = (['both', 'left', 'right'] as const)
      .map((side) => ({ side, points: points.filter((p) => p.line === side) }))
      .filter((l) => l.points.length > 0)
      .map((l) => ({
        ...l,
        path: l.points.map((p, i) => `${i ? 'L' : 'M'}${x(p.date.getTime()).toFixed(1)} ${y(p.value).toFixed(1)}`).join(''),
      }))
    const xTicks = Array.from({ length: 5 }, (_, i) => start + ((end - start) * i) / 4)
    return { x, y, yTick, yTicks, xTicks, lines, start, end }
  })

  /** The day clicked, kept until another is; the newest while none is. */
  let picked = $state<number | undefined>()
  $effect(() => {
    void metric
    picked = undefined
  })
  const shownDate = $derived.by(() => {
    if (picked == null) return points.at(-1)?.date.getTime()
    let nearest = points[0]!
    for (const p of points) if (Math.abs(p.date.getTime() - picked) < Math.abs(nearest.date.getTime() - picked)) nearest = p
    return nearest.date.getTime()
  })
  const shown = $derived(points.filter((p) => p.date.getTime() === shownDate))

  function pick(event: MouseEvent) {
    const svg = event.currentTarget as SVGSVGElement
    const box = svg.getBoundingClientRect()
    const px = ((event.clientX - box.left) / box.width) * width
    const t = chart.start + ((px - pad.left) / (width - pad.left - pad.right)) * (chart.end - chart.start)
    picked = t
  }

  function cross(cx: number, cy: number, r = 4.5) {
    return `M${cx - r} ${cy - r}L${cx + r} ${cy + r}M${cx + r} ${cy - r}L${cx - r} ${cy + r}`
  }
</script>

{#if points.length === 0}
  <p class="muted">Nothing to draw for this number yet.</p>
{:else}
  <div class="detail" class:tall={chart.lines.length > 1}>
    {#if shown[0]}<div class="muted small">{date(shown[0].date)}</div>{/if}
    {#each shown as p (p.line)}
      {@const source = sourceText(p, unit)}
      <div>
        {#if p.line !== 'both'}{names[p.line]}: {/if}<strong>{metricText(metric, p.value, unit)}</strong>
        {#if source}<span class="muted"> · {source}</span>{/if}
      </div>
    {/each}
  </div>
  <div bind:clientWidth={room}>
    <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions -->
    <svg viewBox="0 0 {width} {height}" role="img" aria-label="Progress over time" onclick={pick}>
      {#each chart.yTicks as tick (tick)}
        <line x1={pad.left} x2={width - pad.right} y1={chart.yTick(tick)} y2={chart.yTick(tick)} class="grid" />
        <text x={width - pad.right + 8} y={chart.yTick(tick) + 4} class="label">{tick.toLocaleString()}</text>
      {/each}
      <text x={width - pad.right + 8} y={12} class="label">{isWeight ? unit : 'reps'}</text>
      {#each chart.xTicks as tick, i (i)}
        <text x={chart.x(tick)} y={height - 8} class="label" text-anchor={i === 0 ? 'start' : i === 4 ? 'end' : 'middle'}>
          {date(new Date(tick), 'short')}
        </text>
      {/each}
      {#if shownDate != null && picked != null}
        <line x1={chart.x(shownDate)} x2={chart.x(shownDate)} y1={pad.top} y2={height - pad.bottom} class="rule" />
      {/if}
      {#each chart.lines as line (line.side)}
        <path d={line.path} fill="none" stroke={colors[line.side]} stroke-width="2.5" stroke-linejoin="round" />
        {#each line.points as p, i (i)}
          {@const cx = chart.x(p.date.getTime())}
          {@const cy = chart.y(p.value)}
          {#if severalShapes && p.mode !== 'bilateral'}
            <path d={cross(cx, cy)} stroke={colors[line.side]} stroke-width="2.5" stroke-linecap="round" />
          {:else}
            <circle {cx} {cy} r="4" fill={colors[line.side]} />
          {/if}
        {/each}
      {/each}
    </svg>
  </div>
  {#if chart.lines.length > 1 || severalShapes}
    <div class="row small legend">
      {#each chart.lines as line (line.side)}
        <span><span class="dot" style:background={colors[line.side]}></span>{names[line.side]}</span>
      {/each}
      {#if severalShapes}
        <span><span class="dot" style:background="var(--muted)"></span>Bilateral</span>
        <span><span class="x">✕</span>Unilateral</span>
      {/if}
    </div>
  {/if}
{/if}

<style>
  svg { width: 100%; height: auto; display: block; cursor: crosshair; }
  .detail { min-height: 2.6rem; margin-bottom: 0.25rem; }
  .detail.tall { min-height: 4rem; }
  .grid { stroke: var(--line); }
  .rule { stroke: var(--muted); stroke-opacity: 0.5; }
  .label { font-size: 11px; fill: var(--muted); }
  .legend { gap: 1rem; margin-top: 0.25rem; }
  .dot { display: inline-block; width: 0.6rem; height: 0.6rem; border-radius: 50%; margin-right: 0.3rem; }
  .x { color: var(--muted); margin-right: 0.3rem; font-size: 0.75rem; }
</style>
