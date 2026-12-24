<script lang="ts">
  import { saving } from '../lib/saving.svelte'

  /** Why the last save did not get through, brought into view: the button may be far below it. */
  let card = $state<HTMLElement>()
  $effect(() => card?.scrollIntoView({ block: 'center' }))
</script>

{#if saving.problem}<div class="card small" role="alert" bind:this={card}>⚠️ {saving.problem}</div>{/if}
