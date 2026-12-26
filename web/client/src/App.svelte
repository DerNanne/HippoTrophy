<script lang="ts">
  import { Page } from './lib/page.svelte'
  import { save as saved, saving, type Save } from './lib/saving.svelte'
  import { Server } from './lib/server'
  import { router, href } from './lib/route.svelte'
  import { date, time } from './lib/format'
  import Overview from './views/Overview.svelte'
  import Workouts from './views/Workouts.svelte'
  import Exercises from './views/Exercises.svelte'
  import Statistics from './views/Statistics.svelte'
  import Templates from './views/Templates.svelte'
  import Gyms from './views/Gyms.svelte'
  import ExportDialog from './components/ExportDialog.svelte'
  import ImportDialog from './components/ImportDialog.svelte'
  import SettingsMenu from './components/SettingsMenu.svelte'
  import SignIn from './components/SignIn.svelte'
  import ClashDialog from './components/ClashDialog.svelte'
  import { contentsOf } from './lib/contents'

  const page = new Page(new Server(location.origin), () => saving.dirty)
  const data = $derived(page.data)
  function refresh() {
    // What went wrong with a save may be what said to reload.
    saving.problem = undefined
    return page.refresh()
  }
  const comeBack = () => page.comeBack()
  let exporting = $state(false)
  let importing = $state(false)

  const save: Save = (operations) => saved(() => page.save(operations))

  function signOut() {
    if (saving.dirty && !confirm('Sign out without saving your changes?')) return
    page.signOut()
  }

  refresh()

  const contents = $derived(data && contentsOf(data.file))

  const tabs = [
    { page: 'overview', title: 'Overview' },
    { page: 'workouts', title: 'Workouts' },
    { page: 'exercises', title: 'Exercises' },
    { page: 'statistics', title: 'Statistics' },
    { page: 'templates', title: 'Templates' },
    { page: 'gyms', title: 'Gyms' },
  ] as const

  /** Where the tabs do not fit, the one that is open is in sight. */
  let nav = $state<HTMLElement>()
  $effect(() => {
    void router.route.page
    const tab = nav?.querySelector<HTMLElement>('[aria-current]')
    if (nav && tab) nav.scrollLeft = tab.offsetLeft - (nav.clientWidth - tab.offsetWidth) / 2
  })

  /** Short, with the year only when it is another one. */
  function changed(at: string): string {
    const day = date(at, new Date(at).getFullYear() === new Date().getFullYear() ? 'short' : 'long')
    return `Last change ${day}, ${time(at)}`
  }
</script>

<svelte:window onfocus={comeBack} ononline={comeBack} />
<svelte:document onvisibilitychange={() => { if (document.visibilityState === 'visible') comeBack() }} />

<header>
  <h1>HippoTrophy <span class="muted">Web</span></h1>
  {#if !page.asksToSignIn}
    <div class="tools">
      {#if data?.changedAt}
        <span class="muted small changed" title="On any of your devices, as far as the server has it">{changed(data.changedAt)}</span>
      {/if}
      <button
        class="icon"
        onclick={refresh}
        disabled={page.loading || saving.busy || saving.dirty}
        aria-label={page.loading ? 'Loading…' : 'Reload'}
        title={saving.dirty ? 'Reload: save or discard your changes first' : 'Reload'}
      >
        <svg class:loading={page.loading} aria-hidden="true" width="19" height="19" viewBox="0 0 24 24" stroke-width="2">
          <path d="M20 11a8 8 0 1 0-.7 4.5" /><path d="M20.5 5v6h-6" />
        </svg>
      </button>
      <SettingsMenu {page} onimport={() => (importing = true)} onexport={() => (exporting = true)} onsignout={signOut} />
    </div>
    <nav bind:this={nav}>
      {#each tabs as tab (tab.page)}
        <a href={href({ page: tab.page })} aria-current={router.route.page === tab.page ? 'page' : undefined}>{tab.title}</a>
      {/each}
    </nav>
  {/if}
</header>

{#snippet signInAgain()}
  <SignIn again={page.user} signIn={(user, password) => page.signIn(user, password)} />
{/snippet}

{#if data}
  <ExportDialog {page} {signInAgain} bind:open={exporting} />
  <ImportDialog {page} {signInAgain} bind:open={importing} />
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
  {:else if !data || !contents}
    {#if !page.problem}<p class="muted">Loading…</p>{/if}
  {:else if router.route.page === 'overview'}
    <Overview file={data.file} />
  {:else if router.route.page === 'workouts'}
    <Workouts file={data.file} {contents} selected={router.route.id} {save} />
  {:else if router.route.page === 'exercises'}
    <Exercises {data} {contents} selected={router.route.identity} {save} />
  {:else if router.route.page === 'templates'}
    <Templates file={data.file} {contents} selected={router.route.id} {save} />
  {:else if router.route.page === 'gyms'}
    <Gyms {contents} selected={router.route.id} {save} />
  {:else}
    <Statistics file={data.file} muscle={router.route.page === 'statistics' ? router.route.muscle : undefined} />
  {/if}
</main>

<style>
  /* One line where it fits; the tabs take a second one where it does not. */
  header {
    display: flex; flex-wrap: wrap; align-items: center; gap: 0.25rem 1.25rem;
    padding: 0.75rem 1.5rem 0; max-width: 1280px; margin: 0 auto;
  }
  h1 { font-size: 1.4rem; margin-right: auto; }
  .tools { display: flex; align-items: center; min-height: 2.9rem; margin-right: -0.6rem; }
  .changed { margin-right: 0.5rem; }
  nav { position: relative; display: flex; gap: 0.15rem; width: 100%; overflow-x: auto; scrollbar-width: none; }
  nav a {
    flex: none; text-decoration: none; padding: 0.5rem 0.9rem; border-radius: 999px; color: var(--muted);
  }
  nav a:focus-visible { outline-offset: -2px; }
  nav a:hover { color: var(--text); }
  nav a[aria-current='page'] { background: var(--card); color: var(--text); font-weight: 600; }
  .loading { animation: turn 0.8s linear infinite; }
  @keyframes turn { to { transform: rotate(360deg); } }
  @media (prefers-reduced-motion: reduce) { .loading { animation: none; } }
  @media (min-width: 1100px) {
    h1 { margin-right: 0; }
    nav { order: 1; width: auto; flex: 1; }
    .tools { order: 2; }
  }
  @media (max-width: 760px) { .changed { display: none; } }
  main { padding: 1rem 1.5rem 3rem; max-width: 1280px; margin: 0 auto; }
  .problem, .note { max-width: 40rem; margin-bottom: 1rem; }
  .note { align-items: center; }
  .again { margin: -2rem 0 1rem; }
  .problem p { margin: 0.5rem 0 0; }
</style>
