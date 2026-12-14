<script lang="ts">
  import type { Loaded } from '../lib/load'
  import { BackupError, readBackup } from '../lib/backup'
  import type { InboxState } from '../lib/inbox'
  import { check, importOperations, neededExercises, planImport, summarize, type ImportChoice, type ImportPlan } from '../lib/importing'
  import { save, saving } from '../lib/saving.svelte'
  import { count, date, time } from '../lib/format'

  /**
   * Backup → Import, through the inbox: pick a file, see what is new in it
   * against what the iPhone will have, and send that. The iPhone takes it
   * like any change from the web app — whole or not at all, with Undo.
   */
  let { data, effective, refreshInbox, open = $bindable(false) }: {
    data: Loaded
    /** Everything once what waits is taken: what the file is compared with. */
    effective: InboxState
    refreshInbox: () => Promise<void>
    open?: boolean
  } = $props()

  let dialog = $state<HTMLDialogElement>()
  let picked = $state<{ name: string; exportedAt: string; plan: ImportPlan } | undefined>()
  let problem = $state<string | undefined>()
  let choice = $state<ImportChoice>({ exercises: true, workouts: true, templates: true })

  $effect(() => {
    if (!dialog) return
    if (open && !dialog.open) {
      picked = undefined
      problem = undefined
      choice = { exercises: true, workouts: true, templates: true }
      dialog.showModal()
    } else if (!open && dialog.open) {
      dialog.close()
    }
  })

  async function read(event: Event & { currentTarget: HTMLInputElement }) {
    const chosen = event.currentTarget.files?.[0]
    event.currentTarget.value = ''
    if (!chosen) return
    problem = undefined
    picked = undefined
    try {
      const { file, photos } = readBackup(new Uint8Array(await chosen.arrayBuffer()))
      picked = { name: chosen.name, exportedAt: file.exportedAt, plan: planImport(file, photos.size, effective) }
    } catch (error) {
      if (error instanceof BackupError && error.kind === 'tooOld') {
        problem = 'This backup is in an older format than HippoTrophy Web reads. Import it on the iPhone, which reads every format from 11 on.'
      } else {
        problem = error instanceof Error ? error.message : String(error)
      }
    }
  }

  const fresh = $derived(picked && {
    workouts: picked.plan.workouts.filter((w) => w.isNew).length,
    knownWorkouts: picked.plan.workouts.filter((w) => !w.isNew).length,
    templates: picked.plan.templates.filter((t) => t.isNew).length,
    knownTemplates: picked.plan.templates.filter((t) => !t.isNew).length,
    exercises: picked.plan.exercises.filter((e) => e.status === 'new').length,
    knownExercises: picked.plan.exercises.filter((e) => e.status === 'same').length,
    differing: picked.plan.exercises.filter((e) => e.status === 'differs').map((e) => e.record.name),
    gyms: picked.plan.gyms.filter((g) => g.status === 'new').length,
    differingGyms: picked.plan.gyms.filter((g) => g.status === 'differs').map((g) => g.record.name),
    machines: picked.plan.machines.filter((m) => m.isNew).length,
  })
  const along = $derived(picked && !choice.exercises ? neededExercises(picked.plan, choice).size : 0)
  const operations = $derived(picked ? importOperations(picked.plan, choice) : [])
  const checked = $derived(operations.length ? check(operations, effective) : undefined)

  async function bring() {
    if (!checked?.ok) return
    if (await save(data.user, operations, refreshInbox)) open = false
  }
</script>

<dialog bind:this={dialog} onclose={() => (open = false)} aria-labelledby="import-title">
  <div class="stack">
    <div class="spread">
      <h2 id="import-title">Import Backup</h2>
      <button onclick={() => (open = false)}>Cancel</button>
    </div>
    <p class="muted small">
      A backup file from HippoTrophy, a ZIP or a JSON. What is new in it goes to the iPhone like any change made here; what is
      there already stays as it is there.
    </p>
    <label class="pick">
      <input type="file" accept=".zip,.json,application/zip,application/json" onchange={read} />
    </label>
    {#if problem}<p class="small">⚠️ {problem}</p>{/if}

    {#if picked && fresh}
      <p class="muted small">{picked.name}, exported {date(picked.exportedAt)}, {time(picked.exportedAt)}.</p>
      <ul class="choices">
        <li>
          <label><input type="checkbox" bind:checked={choice.workouts} disabled={!fresh.workouts} /> Workouts
            <span class="muted">{fresh.workouts} new{fresh.knownWorkouts ? ` · ${fresh.knownWorkouts} here already` : ''}</span></label>
        </li>
        <li>
          <label><input type="checkbox" bind:checked={choice.templates} disabled={!fresh.templates} /> Templates
            <span class="muted">{fresh.templates} new{fresh.knownTemplates ? ` · ${fresh.knownTemplates} here already` : ''}</span></label>
        </li>
        <li>
          <label><input type="checkbox" bind:checked={choice.exercises} disabled={!fresh.exercises} /> My Exercises
            <span class="muted">{fresh.exercises} new{fresh.knownExercises ? ` · ${fresh.knownExercises} here already` : ''}</span></label>
        </li>
        <li class="always">
          Gyms and machines <span class="muted">{count(fresh.gyms, 'new gym')} · {count(fresh.machines, 'new machine')}</span>
        </li>
      </ul>
      <div class="notes small">
        {#if along}<p>{count(along, 'exercise')} the workouts need {along === 1 ? 'comes' : 'come'} along all the same.</p>{/if}
        {#if fresh.differing.length}
          <p>⚠️ {fresh.differing.join(', ')} {fresh.differing.length === 1 ? 'is' : 'are'} on the iPhone already and differ{fresh.differing.length === 1 ? 's' : ''} in the file; {fresh.differing.length === 1 ? 'it stays' : 'they stay'} as on the iPhone.</p>
        {/if}
        {#if fresh.differingGyms.length}
          <p>⚠️ {fresh.differingGyms.join(', ')}: on the iPhone already with other machines; kept as on the iPhone.</p>
        {/if}
        {#if picked.plan.photos}<p>⚠️ Photos do not come along; to bring them in, import the file on the iPhone.</p>{/if}
        {#if picked.plan.measurements}<p>⚠️ Heart rate, calories and what came from Apple Health do not come along; to bring them in, import the file on the iPhone.</p>{/if}
      </div>
      {#if checked && !checked.ok}<p class="small">⚠️ {checked.reason}</p>{/if}
      <div class="row">
        <button class="primary" onclick={bring} disabled={saving.busy || !checked?.ok}>
          {saving.busy ? 'Saving…' : 'Import'}
        </button>
        <span class="muted small">
          {checked?.ok ? summarize(checked.changes) : 'Nothing new to bring.'}
        </span>
      </div>
    {/if}
    {#if saving.problem}<p class="small">⚠️ {saving.problem}</p>{/if}
  </div>
</dialog>

<style>
  dialog {
    border: 0; border-radius: 14px; padding: 1.25rem 1.5rem; width: min(34rem, calc(100vw - 2rem));
    background: var(--card); color: var(--text);
  }
  dialog::backdrop { background: rgb(0 0 0 / 0.4); }
  .choices { list-style: none; margin: 0; padding: 0; }
  .choices li { padding: 0.4rem 0; border-bottom: 1px solid var(--line); display: flex; gap: 0.5rem; }
  .choices label { display: flex; align-items: center; gap: 0.5rem; width: 100%; }
  .choices span { margin-left: auto; }
  .always { padding-left: 1.6rem !important; }
  .notes p, p { margin: 0; }
  .notes { display: flex; flex-direction: column; gap: 0.3rem; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  button:disabled, input:disabled { opacity: 0.45; cursor: default; }
</style>
