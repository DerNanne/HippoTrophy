<script lang="ts">
  import type { SyncValue } from '../lib/sync'
  import { inputText, parseValue, type Typed } from '../lib/editing'
  import { settings } from '../lib/settings.svelte'

  /** One value of a set, typed in; given back as it was typed if it cannot be read. */
  let { value, onvalue }: { value: SyncValue; onvalue: (typed: Typed) => void } = $props()

  let text = $state('')
  const invalid = $derived(value.typed != null)
  $effect(() => {
    text = inputText(value, settings.unit)
  })

  const suffix = $derived(
    value.type === 'weight' || value.type === 'assistance' ? settings.unit : value.type === 'reps' ? 'reps' : value.type === 'time' ? 'm:ss' : value.type === 'heartRate' ? 'bpm' : '',
  )

  function commit() {
    onvalue(parseValue(value.type, text, settings.unit) ?? { typed: text })
  }
</script>

<label class="value" class:invalid class:wide={value.type === 'text'} title={invalid ? `${value.label}: not a ${value.type === 'time' ? 'time' : 'number'}` : value.label}>
  <span class="muted small">{value.label}</span>
  <span class="field">
    <input
      bind:value={text}
      onchange={commit}
      inputmode={value.type === 'text' ? 'text' : 'decimal'}
      aria-label={value.label}
      aria-invalid={invalid}
    />
    {#if suffix}<span class="muted small">{suffix}</span>{/if}
  </span>
</label>

<style>
  .value { display: inline-flex; flex-direction: column; gap: 0.1rem; margin-right: 0.75rem; }
  .field { display: inline-flex; align-items: center; gap: 0.3rem; }
  input {
    font: inherit; color: inherit; background: var(--fill); border: 1px solid transparent; border-radius: 6px;
    padding: 0.2rem 0.4rem; width: 5rem; font-variant-numeric: tabular-nums;
  }
  .wide input { width: 12rem; }
  .invalid input { border-color: #ff9f0a; }
</style>
