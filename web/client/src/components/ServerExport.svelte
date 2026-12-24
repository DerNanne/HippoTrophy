<script lang="ts">
  import { untrack, type Snippet } from 'svelte'
  import type { BackupFile } from '../lib/backup'
  import { download, everything, exportBackup, isEmpty, photosIn, summary, type Selection } from '../lib/exporting'
  import { count, date, time } from '../lib/format'
  import type { Page } from '../lib/page.svelte'
  import { problemLine } from '../lib/problem'
  import type { Day } from '../lib/server'

  /**
   * Backup → Export on the sync server: how everything is now, or how it was
   * at the end of a day the server keeps a copy of. Either way it is a
   * backup as the iPhone writes one, for the iPhone and the import here to
   * read.
   */
  let { page, signInAgain, open = $bindable(false) }: {
    page: Page
    /** Asks for the password once more: the dialog covers the page's own. */
    signInAgain: Snippet
    open?: boolean
  } = $props()

  let dialog = $state<HTMLDialogElement>()
  let selection = $state<Selection>({ ...everything })
  let days = $state.raw<Day[] | undefined>()
  let from = $state('')
  /** Of the day picked; nothing while it is on its way. */
  let copy = $state.raw<BackupFile | undefined>()
  let busy = $state(false)
  let problem = $state<string | undefined>()

  const day = $derived(days?.find((d) => d.day === from))
  const now = $derived(page.data?.file)
  const shown = $derived(day ? copy : now)
  const counts = (file: BackupFile) => {
    const { ownExercises, workouts, templates } = summary(file, new Map())
    return { ownExercises, workouts, templates, photos: photosIn(file, { ...selection, photos: true }).length }
  }
  const counted = $derived(shown && counts(shown))
  const today = $derived(day && now ? counts(now) : undefined)
  const hasPhotos = $derived(!!shown && photosIn(shown, everything).length > 0)

  /** One thing at a time, with what went wrong said here. Nothing when it did, or when somebody has to sign in first. */
  async function doing<T>(work: () => Promise<T | undefined>): Promise<T | undefined> {
    busy = true
    problem = undefined
    try {
      return await work()
    } catch (error) {
      problem = problemLine(error)
      return undefined
    } finally {
      busy = false
    }
  }

  async function lookAtDays() {
    days = await doing(() => page.days())
  }

  $effect(() => {
    if (!dialog) return
    if (open && !dialog.open) {
      selection = { ...everything }
      from = ''
      copy = undefined
      days = undefined
      dialog.showModal()
    } else if (!open && dialog.open) {
      dialog.close()
    }
  })

  // On opening, and once somebody signed in again who had to.
  $effect(() => {
    if (open && !page.signInAgain && untrack(() => !days && !busy)) lookAtDays()
  })

  async function pick(next: string) {
    from = next
    copy = undefined
    const picked = day
    if (picked) copy = await doing(() => page.backup(picked))
    // Not that day after all: back to what there is.
    if (picked && !copy) from = ''
  }

  async function save() {
    const [picked, made] = [day, copy]
    await doing(async () => {
      const file = picked ? made : await page.backup()
      const photos = file && (await page.photos(photosIn(file, selection)))
      if (!file || !photos) return
      const out = exportBackup(file, photos, selection, new Date(file.exportedAt))
      download(out.name, out.type, out.bytes)
      open = false
    })
  }

  const moment = (day: Day) => `${date(day.updatedAt)}, ${time(day.updatedAt)}`
</script>

{#snippet number(value: number | undefined, now: number | undefined)}
  <span class="muted">{value ?? '…'}{#if value !== undefined && now !== undefined && now !== value}&nbsp;· {now} now{/if}</span>
{/snippet}

<dialog bind:this={dialog} onclose={() => (open = false)} aria-labelledby="export-title">
  <div class="stack">
    <div class="spread">
      <h2 id="export-title">Export Backup</h2>
      <button onclick={() => (open = false)}>Cancel</button>
    </div>
    {#if open && page.signInAgain}<div class="again">{@render signInAgain()}</div>{/if}
    <label class="from">
      <span class="muted small">As of</span>
      <select value={from} onchange={(event) => pick(event.currentTarget.value)} disabled={busy}>
        <option value="">Now</option>
        {#each days ?? [] as d (d.day)}<option value={d.day}>{moment(d)}</option>{/each}
      </select>
    </label>

    <ul class="choices">
      <li><label><input type="checkbox" bind:checked={selection.exercises} /> My Exercises {@render number(counted?.ownExercises, today?.ownExercises)}</label></li>
      {#if hasPhotos}
        <li class="inset">
          <label class:off={!counted?.photos}>
            <input type="checkbox" bind:checked={selection.photos} disabled={!counted?.photos} /> Photos {@render number(counted?.photos, today?.photos)}
          </label>
        </li>
      {/if}
      <li><label><input type="checkbox" bind:checked={selection.workouts} /> Workouts {@render number(counted?.workouts, today?.workouts)}</label></li>
      <li><label><input type="checkbox" bind:checked={selection.templates} /> Templates {@render number(counted?.templates, today?.templates)}</label></li>
    </ul>
    <p class="muted small">
      Everything you leave on lands in one file. Turn parts off to share just those — your exercise list without your training history, for example.
      {#if hasPhotos}With photos, the file is a ZIP. Without them it is much smaller, but an import brings no photos back.{/if}
    </p>
    <p class="muted small">
      {#if days?.length}
        The server keeps a copy of {count(days.length, 'earlier day')}, taken after the day’s last change. To bring something back,
        export that day and import the file: an import adds what is missing and leaves the rest.
      {:else if days}
        The server keeps a copy of each day with changes, for the last 14 of them. There is none yet.
      {/if}
    </p>
    {#if problem}<p class="small" role="alert">⚠️ {problem}</p>{/if}
    <div class="row">
      <button class="primary" onclick={save} disabled={busy || !shown || isEmpty(selection)}>{busy ? 'One Moment…' : 'Export'}</button>
    </div>
  </div>
</dialog>

<style>
  dialog {
    border: 0; border-radius: 14px; padding: 1.25rem 1.5rem; width: min(32rem, calc(100vw - 2rem));
    background: var(--card); color: var(--text);
  }
  .again > :global(*) { margin: 0; border: 1px solid var(--line); }
  dialog::backdrop { background: rgb(0 0 0 / 0.4); }
  .from { display: flex; align-items: baseline; gap: 0.5rem; flex-wrap: wrap; }
  select { font: inherit; color: inherit; background: var(--fill); border: 1px solid transparent; border-radius: 6px; padding: 0.35rem 0.5rem; max-width: 100%; }
  .choices { list-style: none; margin: 0; padding: 0; }
  .choices li { padding: 0.4rem 0; border-bottom: 1px solid var(--line); }
  .choices label { display: flex; align-items: center; gap: 0.5rem; }
  .choices label span { margin-left: auto; }
  .inset { padding-left: 1.5rem !important; }
  .off { opacity: 0.5; }
  p { margin: 0; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  button:disabled { opacity: 0.45; cursor: default; }
</style>
