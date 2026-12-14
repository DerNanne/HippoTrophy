<script lang="ts">
  import { load, LoadError, type Loaded } from './lib/load'
  import { BackupError } from './lib/backup'
  import { router, href } from './lib/route.svelte'
  import { settings, save } from './lib/settings.svelte'
  import { date, time } from './lib/format'
  import Overview from './views/Overview.svelte'
  import Workouts from './views/Workouts.svelte'
  import Exercises from './views/Exercises.svelte'
  import Statistics from './views/Statistics.svelte'
  import Templates from './views/Templates.svelte'
  import Gyms from './views/Gyms.svelte'
  import ExportDialog from './components/ExportDialog.svelte'
  import ImportDialog from './components/ImportDialog.svelte'
  import { loadInbox } from './lib/dav'
  import { applied, plan, stateOf } from './lib/inbox'

  let data = $state<Loaded | undefined>()
  let problem = $state<{ message: string; hint?: string } | undefined>()
  let loading = $state(false)
  let exporting = $state(false)
  let importing = $state(false)

  async function refresh() {
    loading = true
    try {
      data = await load()
      problem = undefined
    } catch (error) {
      if (error instanceof LoadError) problem = { message: error.message, hint: error.hint }
      else if (error instanceof BackupError) problem = { message: error.message }
      else problem = { message: 'The backup could not be read.', hint: String(error) }
    } finally {
      loading = false
    }
  }

  /** After a save here: the backup is the same, only the inbox moved. */
  async function refreshInbox() {
    if (!data) return
    data.inbox = await loadInbox(data.user)
  }

  refresh()

  // What the iPhone will have once it takes what waits — every page shows
  // that, so a change saved here shows at once, marked as waiting.
  const backup = $derived(data ? stateOf(data.file) : undefined)
  const planned = $derived(data && backup ? plan($state.snapshot(data.inbox).waiting, backup) : undefined)
  const shown = $derived(data && planned ? applied(data.file, planned.result) : undefined)

  const tabs = [
    { page: 'overview', title: 'Overview' },
    { page: 'workouts', title: 'Workouts' },
    { page: 'exercises', title: 'Exercises' },
    { page: 'statistics', title: 'Statistics' },
    { page: 'templates', title: 'Templates' },
    { page: 'gyms', title: 'Gyms' },
  ] as const
</script>

<header>
  <div class="spread top">
    <h1>HippoTrophy <span class="muted">Web</span></h1>
    <div class="row">
      {#if data}
        <span class="muted small" title="When the iPhone app last uploaded">
          Backup from {date(data.file.exportedAt)}, {time(data.file.exportedAt)}
        </span>
      {/if}
      <button onclick={refresh} disabled={loading}>{loading ? 'Loading…' : 'Reload'}</button>
      <button onclick={() => (importing = true)} disabled={!data}>Import</button>
      <button onclick={() => (exporting = true)} disabled={!data}>Export</button>
      <div class="row" role="group" aria-label="Weight unit">
        {#each ['kg', 'lb'] as const as unit (unit)}
          <button aria-pressed={settings.unit === unit} onclick={() => { settings.unit = unit; save('unit') }}>{unit}</button>
        {/each}
      </div>
    </div>
  </div>
  <nav class="row">
    {#each tabs as tab (tab.page)}
      <a href={href({ page: tab.page })} aria-current={router.route.page === tab.page ? 'page' : undefined}>{tab.title}</a>
    {/each}
  </nav>
</header>

{#if data}<ExportDialog {data} bind:open={exporting} />{/if}
{#if data && planned}<ImportDialog {data} effective={planned.result} {refreshInbox} bind:open={importing} />{/if}

<main>
  {#if problem}
    <div class="card problem">
      <h2>⚠️ {problem.message}</h2>
      {#if problem.hint}<p>{problem.hint}</p>{/if}
    </div>
  {:else if !data || !shown || !planned || !backup}
    <p class="muted">Loading the backup…</p>
  {:else if router.route.page === 'overview'}
    <Overview file={shown} />
  {:else if router.route.page === 'workouts'}
    <Workouts {data} file={shown} {planned} {backup} selected={router.route.id} reload={refresh} {refreshInbox} />
  {:else if router.route.page === 'exercises'}
    <Exercises {data} file={shown} {planned} {backup} selected={router.route.identity} reload={refresh} {refreshInbox} />
  {:else if router.route.page === 'templates'}
    <Templates {data} file={shown} {planned} {backup} selected={router.route.id} reload={refresh} {refreshInbox} />
  {:else if router.route.page === 'gyms'}
    <Gyms {data} {planned} {backup} selected={router.route.id} reload={refresh} {refreshInbox} />
  {:else}
    <Statistics file={shown} muscle={router.route.page === 'statistics' ? router.route.muscle : undefined} />
  {/if}
</main>

<style>
  header { padding: 1rem 1.5rem 0; max-width: 1280px; margin: 0 auto; }
  .top { align-items: center; flex-wrap: wrap; }
  h1 { font-size: 1.4rem; }
  nav { margin-top: 0.75rem; gap: 0.25rem; }
  nav a {
    text-decoration: none; padding: 0.4rem 0.9rem; border-radius: 999px; color: var(--muted);
  }
  nav a:hover { color: var(--text); }
  nav a[aria-current='page'] { background: var(--card); color: var(--text); font-weight: 600; }
  main { padding: 1rem 1.5rem 3rem; max-width: 1280px; margin: 0 auto; }
  .problem { max-width: 40rem; }
  .problem p { margin: 0.5rem 0 0; }
</style>
