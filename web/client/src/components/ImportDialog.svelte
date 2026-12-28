<script lang="ts">
  import type { Snippet } from 'svelte'
  import { BackupError } from '../lib/backup'
  import { addedText, unpack, type ImportChoice, type Unpacked } from '../lib/bringing'
  import { count, date, time } from '../lib/format'
  import { isDecided, openQuestions } from '../lib/importPlan'
  import type { Page } from '../lib/page.svelte'
  import { save as saved, saving } from '../lib/saving.svelte'
  import ImportReview from './ImportReview.svelte'

  /**
   * Backup → Import: pick a file, see what of it is not
   * there yet, and add that. Every other device has it with its next sync.
   */
  let { page, signInAgain, open = $bindable(false) }: {
    page: Page
    /** Asks for the password once more: the dialog covers the page's own. */
    signInAgain: Snippet
    open?: boolean
  } = $props()

  const everything: ImportChoice = { exercises: true, workouts: true, templates: true }

  let dialog = $state<HTMLDialogElement>()
  let picked = $state.raw<{ name: string; unpacked: Unpacked } | undefined>()
  let problem = $state<string | undefined>()
  let choice = $state<ImportChoice>({ ...everything })

  $effect(() => {
    if (!dialog) return
    if (open && !dialog.open) {
      picked = undefined
      problem = undefined
      choice = { ...everything }
      saving.problem = undefined
      dialog.showModal()
    } else if (!open && dialog.open) {
      dialog.close()
    }
  })

  async function read(event: Event & { currentTarget: HTMLInputElement }) {
    const chosen = event.currentTarget.files?.[0]
    if (!chosen) return
    problem = undefined
    picked = undefined
    saving.problem = undefined
    try {
      choice = { exercises: choice.exercises, workouts: choice.workouts, templates: choice.templates }
      picked = { name: chosen.name, unpacked: await unpack(new Uint8Array(await chosen.arrayBuffer())) }
    } catch (error) {
      if (error instanceof BackupError && error.kind === 'tooOld') {
        problem = 'This backup is in an older format than HippoTrophy Web reads. Import it on the iPhone, which reads every format from 11 on.'
      } else {
        problem = error instanceof Error ? error.message : String(error)
      }
    }
  }

  const file = $derived(picked?.unpacked.arriving.file)
  /** With all of it, for the lines; and with what is ticked, for the button. */
  const whole = $derived(picked && page.outlook(picked.unpacked, everything))
  const outlook = $derived(picked && page.outlook(picked.unpacked, choice))
  /** How many exercises somebody still has to decide about. */
  const undecided = $derived(outlook ? openQuestions(outlook.plan, choice).length : 0)
  const along = $derived(choice.exercises ? 0 : (outlook?.added.exercises ?? 0))

  async function bring() {
    const unpacked = picked?.unpacked
    if (unpacked && (await saved(() => page.bring(unpacked, choice)))) open = false
  }
</script>

{#snippet line(added: number, known: number)}
  <span class="muted">{added} new{known ? ` · ${known} here already` : ''}</span>
{/snippet}

<dialog bind:this={dialog} oncancel={(event) => saving.busy && event.preventDefault()} onclose={() => { open = false; saving.problem = undefined }} aria-labelledby="import-title">
  <div class="stack">
    <div class="spread">
      <h2 id="import-title">Import Backup</h2>
      <button onclick={() => (open = false)} disabled={saving.busy}>Cancel</button>
    </div>
    {#if open && page.signInAgain}<div class="again">{@render signInAgain()}</div>{/if}
    <p class="muted small">
      A backup file from HippoTrophy, a ZIP or a JSON. What is new in it is added here and on your other devices; what is here
      already stays as it is, but an exercise of yours may gain fields.
    </p>
    <label class="pick">
      <input type="file" accept=".zip,.json,application/zip,application/json" onchange={read} disabled={saving.busy} aria-label="Backup file"
        onclick={(event) => (event.currentTarget.value = '')} />
    </label>
    {#if problem}<p class="small" role="alert">⚠️ {problem}</p>{/if}

    {#if picked && file && whole && outlook}
      <p class="muted small">{picked.name}, exported {date(file.exportedAt)}, {time(file.exportedAt)}.</p>
      <ul class="choices">
        <li>
          <label><input type="checkbox" bind:checked={choice.workouts} disabled={!whole.added.workouts} /> Workouts {@render line(whole.added.workouts, whole.known.workouts)}</label>
        </li>
        <li>
          <label><input type="checkbox" bind:checked={choice.templates} disabled={!whole.added.templates} /> Templates {@render line(whole.added.templates, whole.known.templates)}</label>
        </li>
        <li>
          <label><input type="checkbox" bind:checked={choice.exercises} /> My Exercises {@render line(whole.added.exercises, whole.known.exercises)}</label>
        </li>
        <li class="always">
          Gyms and machines <span class="muted">{count(whole.added.gyms, 'new gym')} · {count(whole.added.machines, 'new machine')}</span>
        </li>
      </ul>
      <div class="notes small">
        {#if along}<p>{count(along, 'exercise')} the workouts need {along === 1 ? 'comes' : 'come'} along all the same.</p>{/if}
        {#if choice.exercises && outlook.differing.length}
          <p>⚠️ {outlook.differing.join(', ')} {outlook.differing.length === 1 ? 'is' : 'are'} here already and differ{outlook.differing.length === 1 ? 's' : ''} in the file; {outlook.differing.length === 1 ? 'it stays' : 'they stay'} as here.</p>
        {/if}
        {#if outlook.photosMissing}<p>⚠️ {count(outlook.photosMissing, 'photo')} named in the file {outlook.photosMissing === 1 ? 'is' : 'are'} not in it.</p>{/if}
      </div>
      <ImportReview plan={outlook.plan} bind:choice busy={saving.busy} />
      <div class="row">
        <button class="primary" onclick={bring} disabled={saving.busy || !outlook.changes || !isDecided(outlook.plan, choice)}>{saving.busy ? 'Importing…' : 'Import'}</button>
        <span class="muted small">{undecided ? `${count(undecided, 'exercise')} to decide` : addedText(outlook)}</span>
      </div>
    {/if}
    {#if saving.problem}<p class="small" role="alert">⚠️ {saving.problem}</p>{/if}
  </div>
</dialog>

<style>
  dialog {
    border: 0; border-radius: 14px; padding: 1.25rem 1.5rem; width: min(34rem, calc(100vw - 2rem));
    background: var(--card); color: var(--text);
  }
  .again > :global(*) { margin: 0; border: 1px solid var(--line); }
  dialog::backdrop { background: rgb(0 0 0 / 0.4); }
  .choices { list-style: none; margin: 0; padding: 0; }
  .choices li { padding: 0.4rem 0; border-bottom: 1px solid var(--line); display: flex; gap: 0.5rem; }
  .choices label { display: flex; align-items: center; gap: 0.5rem; width: 100%; }
  .choices span { margin-left: auto; }
  .always { padding-left: 1.6rem !important; }
  .notes p, p { margin: 0; }
  .notes { display: flex; flex-direction: column; gap: 0.3rem; }
  button:disabled, input:disabled { opacity: 0.45; cursor: default; }
</style>
