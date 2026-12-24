<script lang="ts">
  import { choiceTexts, clashText } from '../lib/clashes'
  import type { Question } from '../lib/page.svelte'

  /** Which version stands, of what was changed here and on another device. Nothing is saved until somebody says so. */
  let { question }: { question: Question } = $props()

  const texts = $derived(choiceTexts(question.clashes))
  let dialog = $state<HTMLDialogElement>()
  $effect(() => dialog?.showModal())
</script>

<!-- Escape calls it off, like Cancel. -->
<dialog bind:this={dialog} oncancel={(event) => { event.preventDefault(); question.answer() }} aria-labelledby="clash-title">
  <div class="stack">
    <h2 id="clash-title">⚠️ Changed on Another Device Too</h2>
    {#each question.clashes as clash (clash.record)}
      <p>{clashText(clash)}</p>
    {/each}
    <p class="muted small">With Cancel nothing is saved, and what you changed stays on the page.</p>
    <div class="row">
      <button class="primary" onclick={() => question.answer('mine')}>{texts.mine}</button>
      <button onclick={() => question.answer('theirs')}>{texts.theirs}</button>
      <button class="cancel" onclick={() => question.answer()}>Cancel</button>
    </div>
  </div>
</dialog>

<style>
  dialog {
    border: 0; border-radius: 14px; padding: 1.25rem 1.5rem; width: min(32rem, calc(100vw - 2rem));
    background: var(--card); color: var(--text);
  }
  dialog::backdrop { background: rgb(0 0 0 / 0.4); }
  p { margin: 0; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  .cancel { margin-left: auto; }
</style>
