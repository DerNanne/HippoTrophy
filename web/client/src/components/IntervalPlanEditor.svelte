<script lang="ts">
  import { inputText, parseValue } from '../lib/editing'
  import { duration } from '../lib/format'
  import {
    intensities, maxRounds, maxSteps, standardCoolDown, standardPlan, standardWarmUp, totalSeconds, type IntervalPlan, type Step,
  } from '../lib/intervals'

  /** An interval training planned as a whole: warm-up, a block and its rounds, cool-down. */
  let { plan, setting, target = false, onchange }: {
    plan: IntervalPlan
    /** The title of the level or the incline, where the exercise has one. */
    setting?: string
    /** Whether the exercise has a field for the heart rate to train at. */
    target?: boolean
    onchange: (plan: IntervalPlan) => void
  } = $props()

  function change(index: number, step: Step) {
    onchange({ ...plan, block: plan.block.map((s, i) => (i === index ? step : s)) })
  }

  function move(index: number, by: -1 | 1) {
    const block = [...plan.block]
    ;[block[index], block[index + by]] = [block[index + by]!, block[index]!]
    onchange({ ...plan, block })
  }

  function add() {
    const last = plan.block.at(-1)
    const next = last && last.intensity !== 'Easy' ? standardPlan.block[1]! : standardPlan.block[0]!
    onchange({ ...plan, block: [...plan.block, { ...next }] })
  }

  function toggle(end: 'warmUp' | 'coolDown', on: boolean) {
    const { [end]: _, ...rest } = plan
    onchange(on ? { ...rest, [end]: { ...(end === 'warmUp' ? standardWarmUp : standardCoolDown) } } : rest)
  }

  /** What was typed, or as before where it cannot be read. */
  function seconds(input: HTMLInputElement, step: Step): Step {
    const read = parseValue('time', input.value, 'kg')
    if (read) return { ...step, seconds: Math.round(read.number ?? 0) }
    input.value = time(step)
    return step
  }

  function level(input: HTMLInputElement, step: Step): Step {
    const { setting: before, ...rest } = step
    const read = parseValue('number', input.value, 'kg')
    if (read) return read.number != null ? { ...rest, setting: read.number } : rest
    input.value = before == null ? '' : String(before)
    return step
  }

  function heartRate(input: HTMLInputElement, step: Step): Step {
    const { target: before, ...rest } = step
    const read = parseValue('heartRate', input.value, 'kg')
    if (read) return read.number ? { ...rest, target: read.number } : rest
    input.value = before === undefined ? '' : String(before)
    return step
  }

  const time = (step: Step) => (step.seconds > 0 ? inputText({ key: '', label: '', type: 'time', number: step.seconds }, 'kg') : '')
</script>

{#snippet values(step: Step, name: string, set: (step: Step) => void)}
  <input class="time" value={time(step)} onchange={(e) => set(seconds(e.currentTarget, step))} placeholder="no end" aria-label="{name}: duration" title="m:ss, or empty for one without an end" />
  {#if setting}
    <input class="level" value={step.setting ?? ''} onchange={(e) => set(level(e.currentTarget, step))} placeholder={setting} inputmode="decimal" aria-label="{name}: {setting}" title={setting} />
  {/if}
  {#if target}
    <label class="target" title="Target heart rate">♥ <input class="level" value={step.target ?? ''} onchange={(e) => set(heartRate(e.currentTarget, step))} placeholder="bpm" inputmode="numeric" aria-label="{name}: target heart rate" /></label>
  {/if}
{/snippet}

<div class="plan">
  <div class="line">
    <label class="name"><input type="checkbox" checked={plan.warmUp !== undefined} onchange={(e) => toggle('warmUp', e.currentTarget.checked)} /> Warm-Up</label>
    {#if plan.warmUp}{@render values(plan.warmUp, 'Warm-up', (warmUp) => onchange({ ...plan, warmUp }))}{/if}
  </div>
  {#each plan.block as step, i (i)}
    <div class="line">
      <select class="name" value={step.intensity} onchange={(e) => change(i, { ...step, intensity: e.currentTarget.value })} aria-label="Interval {i + 1}: intensity">
        {#each intensities as intensity (intensity)}<option value={intensity}>{intensity}</option>{/each}
        {#if !intensities.includes(step.intensity)}<option value={step.intensity}>{step.intensity || 'None'}</option>{/if}
      </select>
      {@render values(step, `Interval ${i + 1}`, (next) => change(i, next))}
      <button onclick={() => move(i, -1)} disabled={i === 0} aria-label="Move interval {i + 1} up" title="Move up">↑</button>
      <button onclick={() => move(i, 1)} disabled={i === plan.block.length - 1} aria-label="Move interval {i + 1} down" title="Move down">↓</button>
      <button onclick={() => onchange({ ...plan, block: plan.block.filter((_, k) => k !== i) })} disabled={plan.block.length < 2} aria-label="Remove interval {i + 1}" title="Remove interval">✕</button>
    </div>
  {/each}
  <div class="line">
    <button onclick={add} disabled={plan.block.length >= maxSteps}>Add Interval</button>
    <label>× <input
      class="level" type="number" min="1" max={maxRounds} value={plan.rounds} aria-label="Rounds"
      onchange={(e) => {
        const rounds = Math.min(maxRounds, Math.max(1, Math.trunc(e.currentTarget.valueAsNumber) || 1))
        e.currentTarget.value = String(rounds)
        onchange({ ...plan, rounds })
      }}
    /> rounds</label>
  </div>
  <div class="line">
    <label class="name"><input type="checkbox" checked={plan.coolDown !== undefined} onchange={(e) => toggle('coolDown', e.currentTarget.checked)} /> Cool-Down</label>
    {#if plan.coolDown}{@render values(plan.coolDown, 'Cool-down', (coolDown) => onchange({ ...plan, coolDown }))}{/if}
  </div>
  <p class="muted small">{duration(totalSeconds(plan))} in all. Your iPhone and Apple Watch lead you through it.</p>
</div>

<style>
  .plan { display: flex; flex-direction: column; gap: 0.4rem; }
  .line { display: flex; flex-wrap: wrap; align-items: center; gap: 0.5rem; min-height: 2rem; }
  .name { width: 8rem; }
  input:not([type='checkbox']), select {
    font: inherit; color: inherit; background: var(--fill); border: 1px solid transparent; border-radius: 6px; padding: 0.2rem 0.4rem;
  }
  .time { width: 5rem; font-variant-numeric: tabular-nums; }
  .level { width: 5rem; }
  .target { white-space: nowrap; }
  button:disabled { opacity: 0.45; cursor: default; }
  p { margin: 0; }
</style>
