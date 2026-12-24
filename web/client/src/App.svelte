<script lang="ts">
  import { Page } from './lib/page.svelte'
  import { leave, save as saved, saving, type Save } from './lib/saving.svelte'
  import { Server } from './lib/server'
  import { router, href } from './lib/route.svelte'
  import { settings, save as keep } from './lib/settings.svelte'
  import { date, time } from './lib/format'
  import Overview from './views/Overview.svelte'
  import Workouts from './views/Workouts.svelte'
  import Exercises from './views/Exercises.svelte'
  import Statistics from './views/Statistics.svelte'
  import Templates from './views/Templates.svelte'
  import Gyms from './views/Gyms.svelte'
  import ExportDialog from './components/ExportDialog.svelte'
  import ImportDialog from './components/ImportDialog.svelte'
  import ServerExport from './components/ServerExport.svelte'
  import ServerImport from './components/ServerImport.svelte'
  import SignIn from './components/SignIn.svelte'
  import ClashDialog from './components/ClashDialog.svelte'
  import { loadInbox, send } from './lib/dav'
  import { applied, plan, stateOf } from './lib/inbox'

  const page = new Page(new Server(location.origin), undefined, () => saving.dirty)
  const data = $derived(page.data)
  const refresh = () => page.refresh()
  const comeBack = () => page.comeBack()
  let exporting = $state(false)
  let importing = $state(false)

  /** After a save here: the backup is the same, only the inbox moved. */
  async function refreshInbox() {
    if (page.data) page.data = { ...page.data, inbox: await loadInbox(page.data.user) }
  }

  /** One save: into the document on the sync server, or as one file into the inbox, for the iPhone to take. */
  const save: Save = (operations) =>
    saved(async () => {
      if (!page.data || page.data.synced) return page.save(operations)
      await send(page.data.user, operations)
      await refreshInbox()
      return true
    })

  function signOut() {
    if (saving.dirty && !confirm('Sign out without saving your changes?')) return
    page.signOut()
  }

  refresh()

  // What the iPhone will have once it takes what waits — every page shows
  // that, so a change saved here shows at once, marked as waiting.
  const backup = $derived(data ? stateOf(data.file) : undefined)
  const planned = $derived(data && backup ? plan(data.inbox.waiting, backup) : undefined)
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

<svelte:window onfocus={comeBack} ononline={comeBack} />
<svelte:document onvisibilitychange={() => { if (document.visibilityState === 'visible') comeBack() }} />

<header>
  <div class="spread top">
    <h1>HippoTrophy <span class="muted">Web</span></h1>
    <div class="row">
      {#if data?.synced}
        {#if data.synced.changedAt}
          <span class="muted small" title="On any of your devices, as far as the server has it">
            Last change {date(data.synced.changedAt)}, {time(data.synced.changedAt)}
          </span>
        {/if}
      {:else if data}
        <span class="muted small" title="When the iPhone app last uploaded">
          Backup from {date(data.file.exportedAt)}, {time(data.file.exportedAt)}
        </span>
      {/if}
      {#if !page.asksToSignIn}
        <button
          onclick={refresh}
          disabled={page.loading || saving.busy || saving.dirty}
          title={saving.dirty ? 'Save or discard your changes first' : undefined}
        >{page.loading ? 'Loading…' : 'Reload'}</button>
        {#if data}
          <!-- What comes takes the place of what is typed, as with Reload. The inbox leaves the page as it is. -->
          <button
            onclick={() => (importing = true)}
            disabled={!!data.synced && (saving.busy || saving.dirty)}
            title={data.synced && saving.dirty ? 'Save or discard your changes first' : undefined}
          >Import</button>
          <button onclick={() => (exporting = true)}>Export</button>
        {/if}
        <div class="row" role="group" aria-label="Weight unit">
          {#each ['kg', 'lb'] as const as unit (unit)}
            <button aria-pressed={settings.unit === unit} onclick={() => { settings.unit = unit; keep('unit') }}>{unit}</button>
          {/each}
        </div>
      {/if}
      {#if page.user !== undefined}
        <button onclick={signOut} disabled={saving.busy} title="Signed in as {page.user}">Sign Out</button>
      {/if}
    </div>
  </div>
  {#if !page.asksToSignIn}
    <nav class="row">
      {#each tabs as tab (tab.page)}
        <a href={href({ page: tab.page })} onclick={leave} aria-current={router.route.page === tab.page ? 'page' : undefined}>{tab.title}</a>
      {/each}
    </nav>
  {/if}
</header>

{#snippet signInAgain()}
  <SignIn again={page.user} signIn={(user, password) => page.signIn(user, password)} />
{/snippet}

{#if data?.synced}
  <ServerExport {page} {signInAgain} bind:open={exporting} />
  <ServerImport {page} {signInAgain} bind:open={importing} />
{:else if data && planned}
  <ExportDialog {data} bind:open={exporting} />
  <ImportDialog {data} effective={planned.result} {save} bind:open={importing} />
{/if}

{#if page.question}<ClashDialog question={page.question} />{/if}

<main>
  {#if page.problem}
    <div class="card problem">
      <h2>⚠️ {page.problem.message}</h2>
      {#if page.problem.hint}<p>{page.problem.hint}</p>{/if}
    </div>
  {/if}
  {#if page.note}
    <div class="card small note spread">
      <span>{page.note}</span>
      <button onclick={() => (page.note = undefined)}>OK</button>
    </div>
  {/if}
  {#if page.signInAgain}
    <div class="again">{@render signInAgain()}</div>
  {/if}
  {#if page.asksToSignIn}
    <SignIn signIn={(user, password) => page.signIn(user, password)} />
  {:else if !data || !shown || !planned || !backup}
    {#if !page.problem}<p class="muted">Loading…</p>{/if}
  {:else if router.route.page === 'overview'}
    <Overview file={shown} />
  {:else if router.route.page === 'workouts'}
    <Workouts {data} file={shown} {planned} {backup} selected={router.route.id} {save} reload={refresh} {refreshInbox} />
  {:else if router.route.page === 'exercises'}
    <Exercises {data} file={shown} {planned} {backup} selected={router.route.identity} {save} reload={refresh} {refreshInbox} />
  {:else if router.route.page === 'templates'}
    <Templates {data} file={shown} {planned} {backup} selected={router.route.id} {save} reload={refresh} {refreshInbox} />
  {:else if router.route.page === 'gyms'}
    <Gyms {data} {planned} {backup} selected={router.route.id} {save} reload={refresh} {refreshInbox} />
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
  .problem, .note { max-width: 40rem; margin-bottom: 1rem; }
  .note { align-items: center; }
  .again { margin: -2rem 0 1rem; }
  .problem p { margin: 0.5rem 0 0; }
</style>
