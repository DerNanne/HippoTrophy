<script lang="ts">
  import type { BackupFile } from '../lib/backup'
  import { MuscleHistory, heat, heatColor, periodNames, periods, weighted, type Period } from '../lib/stats'
  import { categories, muscle as muscleOf, muscleGroups, muscleNames, type MuscleGroup } from '../lib/training'
  import { date } from '../lib/format'
  import { age } from '../lib/performance'
  import { go, href } from '../lib/route.svelte'
  import { settings, save } from '../lib/settings.svelte'
  import BodyMap from '../components/BodyMap.svelte'
  import MuscleDetail from '../components/MuscleDetail.svelte'

  /**
   * The app's Statistics tab: the heat map for a period and the categories
   * counted, the sets per muscle group beside it; a muscle, clicked on the
   * map or in the list, opens its history.
   */
  let { file, muscle }: { file: BackupFile; muscle?: string } = $props()

  /** Strength alone unless more are picked, as in the app; `''` is No Category. Kept while the page is open. */
  let picked = $state(new Set<string>(['Strength']))
  let period = $state<Period>('month')
  let highlighted = $state<MuscleGroup | undefined>()

  const options = [...categories.map((c) => ({ id: c as string, name: c as string })), { id: '', name: 'No Category' }]

  function toggle(id: string) {
    const next = new Set(picked)
    if (next.has(id)) {
      // The last one stays: a map that counts nothing answers no question.
      if (next.size > 1) next.delete(id)
    } else next.add(id)
    picked = next
  }

  const now = new Date()
  const history = $derived(new MuscleHistory(file, picked))
  const map = $derived(heat(history, period, now, 'local'))
  const ranked = $derived(
    [...muscleGroups].sort((a, b) => weighted(map.sets.get(b)!) - weighted(map.sets.get(a)!)),
  )
  const opened = $derived(muscle ? muscleOf(muscle) : undefined)
  const pick = (m: MuscleGroup) => go({ page: 'statistics', muscle: m })
</script>

{#if opened}
  <MuscleDetail {file} muscle={opened} {now} />
{:else}
<div class="layout">
  <div class="card stack">
    <div class="row" role="group" aria-label="Period">
      {#each periods as p (p)}
        <button aria-pressed={p === period} onclick={() => (period = p)}>{periodNames[p]}</button>
      {/each}
    </div>
    <div class="row" role="group" aria-label="Categories counted">
      {#each options as option (option.id)}
        <button aria-pressed={picked.has(option.id)} onclick={() => toggle(option.id)}>{option.name}</button>
      {/each}
    </div>
    <BodyMap heat={map} figure={settings.figure} bind:highlighted onpick={pick} />
    <div class="spread small">
      <span class="muted">{map.start ? `Since ${date(map.start)}` : 'Nothing logged yet'}</span>
      <span class="row legend">
        <span class="muted">Less</span><span class="scale"></span><span class="muted">More</span>
      </span>
      <span class="row" role="group" aria-label="Figure">
        {#each ['male', 'female'] as const as f (f)}
          <button aria-pressed={settings.figure === f} onclick={() => { settings.figure = f; save('figure') }}>{f === 'male' ? 'Male' : 'Female'}</button>
        {/each}
      </span>
    </div>
    <p class="muted small">Shaded against the muscle group that got the most sets in the period. Click a muscle for its history.</p>
  </div>

  <aside class="card">
    <div class="spread"><h3>Muscle Group</h3><span class="muted small">Sets</span></div>
    <ul class="list">
      {#each ranked as m (m)}
        {@const sets = map.sets.get(m)!}
        {@const last = history.lastTrained(m)}
        <li>
          <a
            class="item"
            href={href({ page: 'statistics', muscle: m })}
            class:active={highlighted === m}
            onmouseenter={() => (highlighted = m)}
            onmouseleave={() => (highlighted = undefined)}
          >
            <span class="swatch" style:background={heatColor(map.share(m)) ?? 'var(--untrained)'}></span>
            <span class="what">
              <span>{muscleNames[m]}</span>
              <span class="muted small">{last ? `Last trained ${age(last, now)}` : 'Not trained yet'}</span>
            </span>
            <span class="n">
              {#if sets.main > 0 || sets.secondary === 0}<strong class:none={!sets.main && !sets.secondary}>{sets.main || sets.secondary ? sets.main : '—'}</strong>{/if}
              {#if sets.secondary > 0}<span class="muted small">+{sets.secondary} secondary</span>{/if}
            </span>
            <span class="chevron muted">›</span>
          </a>
        </li>
      {/each}
    </ul>
    <p class="muted small">
      A set counts for every muscle group its exercise is filed under: for its main ones as a set, for the ones it only helps as a
      secondary set — a set of squats is a set for Quads and Glutes and a secondary one for Adductors. The colour weighs a secondary set
      as half. Past workouts follow how an exercise is filed today.
    </p>
    {#if history.unfiledNames.length}
      <p class="muted small">⚠️ Not counted, because no muscle group is picked for {history.unfiledNames.length === 1 ? 'it' : 'them'}: {history.unfiledNames.join(', ')}.</p>
    {/if}
  </aside>
</div>
{/if}

<style>
  .layout { display: grid; grid-template-columns: 1fr minmax(18rem, 24rem); gap: 1rem; align-items: start; }
  .list { list-style: none; margin: 0.5rem 0; padding: 0; }
  .item { display: flex; align-items: center; gap: 0.7rem; padding: 0.45rem 0.6rem; border-radius: 10px; text-decoration: none; color: inherit; }
  .item:hover, .item.active { background: var(--fill); }
  .what { flex: 1; display: flex; flex-direction: column; }
  .n { display: flex; flex-direction: column; align-items: flex-end; font-variant-numeric: tabular-nums; }
  .none { color: var(--muted); font-weight: 400; }
  .chevron { font-size: 1.1rem; }
  .swatch { flex: none; width: 0.75rem; height: 0.75rem; border-radius: 50%; }
  .legend { gap: 0.4rem; }
  .scale {
    width: 7rem; height: 0.6rem; border-radius: 999px;
    background: linear-gradient(to right, #34c759, #ffcc00, #ff9500, #ff3b30, #af52de);
  }
  @media (max-width: 900px) { .layout { grid-template-columns: 1fr; } }
</style>
