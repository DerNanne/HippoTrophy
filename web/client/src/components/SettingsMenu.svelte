<script lang="ts">
  import { date, time } from '../lib/format'
  import type { Page } from '../lib/page.svelte'
  import { saving } from '../lib/saving.svelte'
  import { save as keep, settings } from '../lib/settings.svelte'

  /**
   * What is picked or done now and then, behind the gear: the weight unit,
   * how exercises are shown, Import and Export, and who is signed in. It lies
   * over the page, so what is being typed there stays. On a phone it comes from below.
   */
  let { page, onimport, onexport, onsignout }: {
    page: Page
    onimport: () => void
    onexport: () => void
    onsignout: () => void
  } = $props()

  let menu = $state<HTMLElement>()

  /** Closed first, so that the focus is back at the gear when a dialog closes, too. */
  function closing(then: () => void) {
    return () => {
      menu?.hidePopover()
      then()
    }
  }
</script>

{#snippet toggle(title: string, what: string, on: boolean, set: (on: boolean) => void)}
  <div class="line">
    <span>
      {title}
      <span class="why muted small">{what}</span>
    </span>
    <div class="units" role="group" aria-label={title}>
      <button aria-pressed={on} onclick={() => set(true)}>On</button>
      <button aria-pressed={!on} onclick={() => set(false)}>Off</button>
    </div>
  </div>
{/snippet}

<button class="icon" popovertarget="settings-menu" aria-label="Settings" title="Settings">
  <svg aria-hidden="true" width="20" height="20" viewBox="0 0 24 24" stroke-width="1.8">
    <circle cx="12" cy="12" r="3" />
    <path d="M10.3 3h3.4l.5 2.5 1.8 1 2.4-.8 1.7 2.9-1.9 1.7v2.1l1.9 1.7-1.7 2.9-2.4-.8-1.8 1-.5 2.5h-3.4l-.5-2.5-1.8-1-2.4.8-1.7-2.9 1.9-1.7v-2.1L3.9 8.6l1.7-2.9 2.4.8 1.8-1z" />
  </svg>
</button>

<div bind:this={menu} id="settings-menu" popover role="dialog" aria-labelledby="settings-title">
  <div class="spread title">
    <h2 id="settings-title">Settings</h2>
    <button class="done" onclick={() => menu?.hidePopover()}>Done</button>
  </div>
  <div class="line">
    <span>Weight Unit</span>
    <div class="units" role="group" aria-label="Weight unit">
      {#each ['kg', 'lb'] as const as unit (unit)}
        <button aria-pressed={settings.unit === unit} onclick={() => { settings.unit = unit; keep('unit') }}>{unit}</button>
      {/each}
    </div>
  </div>
  {@render toggle('Exercise Pictures', 'In templates and workouts', settings.pictures === 'show', (on) => { settings.pictures = on ? 'show' : 'hide'; keep('pictures') })}
  {@render toggle('Compact Workouts', 'Exercises side by side', settings.compact === 'on', (on) => { settings.compact = on ? 'on' : 'off'; keep('compact') })}
  {#if page.data}
    <hr />
    <!-- What comes takes the place of what is typed, as with Reload. -->
    <button class="line action" onclick={closing(onimport)} disabled={saving.busy || saving.dirty}>
      <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" stroke-width="2"><path d="M12 3v12M7 10l5 5 5-5M4 20h16" /></svg>
      <span>
        Import Backup…
        {#if saving.dirty}<span class="why small">Save or discard your changes first</span>{/if}
      </span>
    </button>
    <button class="line action" onclick={closing(onexport)}>
      <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" stroke-width="2"><path d="M12 15V3M7 8l5-5 5 5M4 20h16" /></svg>
      <span>Export Backup…</span>
    </button>
  {/if}
  {#if page.user !== undefined}
    <hr />
    <div class="line account">
      <span class="muted small who">Signed in as {page.user}</span>
      <button class="action" onclick={closing(onsignout)} disabled={saving.busy}>Sign Out</button>
    </div>
  {/if}
  {#if page.data?.changedAt}
    <p class="muted small changed">Last change {date(page.data.changedAt)}, {time(page.data.changedAt)}</p>
  {/if}
</div>

<style>
  /* Below the gear, which is always in the header's first line, at the right edge of the page. */
  [popover] {
    position: absolute; inset: 4.25rem max(1.5rem, calc((100vw - var(--page)) / 2 + 1.5rem)) auto auto; margin: 0;
    width: 20rem; padding: 0.5rem; border: 1px solid var(--tertiary); border-radius: 16px;
    background: var(--raised); color: var(--text); box-shadow: 0 18px 50px rgb(0 0 0 / 0.35);
  }
  .title, .changed { display: none; }
  .line {
    display: flex; align-items: center; justify-content: space-between; gap: 0.75rem;
    min-height: 2.9rem; padding: 0 0.4rem 0 0.75rem;
  }
  .units { flex: none; display: flex; padding: 3px; border-radius: 10px; background: var(--bg); }
  .units button { padding: 0.3rem 1.1rem; }
  .units button[aria-pressed='false'] { background: none; }
  .action { background: none; border-radius: 10px; min-height: 2.9rem; }
  button.line { width: 100%; justify-content: flex-start; text-align: left; }
  .action:hover:not(:disabled) { background: var(--line); }
  .action:disabled { opacity: 0.45; cursor: default; }
  .action svg { flex: none; color: var(--muted); }
  .why { display: block; }
  .account { padding-right: 0; }
  .who { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .account button { flex: none; }
  hr { height: 1px; margin: 0.4rem 0.75rem; border: 0; background: var(--tertiary); }

  @media (max-width: 760px) {
    [popover] {
      position: fixed; inset: auto 0 0; width: auto; border: 0; border-radius: 22px 22px 0 0;
      padding: 1.1rem 0.75rem calc(1.25rem + env(safe-area-inset-bottom));
    }
    [popover]::backdrop { background: rgb(0 0 0 / 0.5); }
    .title { display: flex; align-items: center; padding: 0 0.4rem 0.5rem 0.75rem; }
    .done { background: none; color: var(--accent-text); font-weight: 600; min-height: 2.9rem; }
    .changed { display: block; margin: 0.4rem 0.75rem 0; }
    .line { min-height: 3.3rem; }
    .units button { padding: 0.5rem 1.4rem; }
  }
</style>
