<script lang="ts">
  import type { Loaded } from '../lib/load'
  import { dailyCopies, folderOf } from '../lib/dav'
  import { download, everything, exportBackup, isEmpty, summary, type Selection } from '../lib/exporting'
  import { bytes, date, time } from '../lib/format'

  /**
   * Backup → Export, as in the app: which parts go into the file, then the
   * file to save. Made from the backup the iPhone uploaded last; the day's
   * copies the app keeps on the server are there to take as they are.
   */
  let { data, open = $bindable(false) }: { data: Loaded; open?: boolean } = $props()

  let dialog = $state<HTMLDialogElement>()
  let selection = $state<Selection>({ ...everything })
  let copies = $state<string[] | undefined>()
  let problem = $state<string | undefined>()

  const file = $derived($state.snapshot(data.file))
  const counted = $derived(summary(file, data.photos))
  const photos = $derived([...(selection.exercises ? counted.exercisePhotos : []), ...counted.machinePhotos])
  const hasPhotos = $derived(counted.exercisePhotos.length + counted.machinePhotos.length > 0)
  const waiting = $derived(data.inbox.waiting.length)

  $effect(() => {
    if (!dialog) return
    if (open && !dialog.open) {
      selection = { ...everything }
      problem = undefined
      dialog.showModal()
      dailyCopies(data.user).then((names) => (copies = names), () => (copies = []))
    } else if (!open && dialog.open) {
      dialog.close()
    }
  })

  function save() {
    try {
      const out = exportBackup(file, data.photos, selection)
      download(out.name, out.type, out.bytes)
      open = false
    } catch (error) {
      problem = error instanceof Error ? error.message : String(error)
    }
  }

  function copyName(name: string): string {
    return `hippotrophy-backup-${name}`
  }
</script>

<dialog bind:this={dialog} onclose={() => (open = false)} aria-labelledby="export-title">
  <div class="stack">
    <div class="spread">
      <h2 id="export-title">Export Backup</h2>
      <button onclick={() => (open = false)}>Cancel</button>
    </div>
    <p class="muted small">
      From the backup the iPhone uploaded on {date(file.exportedAt)}, {time(file.exportedAt)}.
      {#if waiting}
        ⚠️ {waiting === 1 ? 'One change' : `${waiting} changes`} saved here {waiting === 1 ? 'is' : 'are'} not in it yet: {waiting === 1 ? 'it comes' : 'they come'} once the iPhone has taken {waiting === 1 ? 'it' : 'them'} and uploaded.
      {/if}
    </p>

    <ul class="choices">
      <li><label><input type="checkbox" bind:checked={selection.exercises} /> My Exercises <span class="muted">{counted.ownExercises}</span></label></li>
      {#if hasPhotos}
        <li class="inset">
          <label class:off={photos.length === 0}>
            <input type="checkbox" bind:checked={selection.photos} disabled={photos.length === 0} /> Photos
            <span class="muted">{photos.length} · {bytes(photos.reduce((a, b) => a + b, 0))}</span>
          </label>
        </li>
      {/if}
      <li><label><input type="checkbox" bind:checked={selection.workouts} /> Workouts <span class="muted">{counted.workouts}</span></label></li>
      <li><label><input type="checkbox" bind:checked={selection.templates} /> Templates <span class="muted">{counted.templates}</span></label></li>
    </ul>
    <p class="muted small">
      Everything you leave on lands in one file. Turn parts off to share just those — your exercise list without your training history, for example.
      {#if hasPhotos}With photos, the file is a ZIP. Without them it is much smaller, but an import brings no photos back.{/if}
    </p>
    {#if problem}<p class="small">⚠️ {problem}</p>{/if}
    <div class="row">
      <button class="primary" onclick={save} disabled={isEmpty(selection)}>Export</button>
    </div>

    <h3>Earlier Copies</h3>
    <p class="muted small">The iPhone keeps one copy a day on the server, of everything, for the last two weeks.</p>
    {#if copies === undefined}
      <p class="muted small">Looking…</p>
    {:else}
      <ul class="copies">
        {#each copies as name (name)}
          <li>
            <a href={`${folderOf(data.user)}history/${encodeURIComponent(name)}`} download={copyName(name)}>
              {date(`${name.slice(0, 10)}T12:00:00`)}
            </a>
          </li>
        {:else}
          <li class="muted small">None yet.</li>
        {/each}
      </ul>
    {/if}
  </div>
</dialog>

<style>
  dialog {
    border: 0; border-radius: 14px; padding: 1.25rem 1.5rem; width: min(32rem, calc(100vw - 2rem));
    background: var(--card); color: var(--text);
  }
  dialog::backdrop { background: rgb(0 0 0 / 0.4); }
  .choices, .copies { list-style: none; margin: 0; padding: 0; }
  .choices li { padding: 0.4rem 0; border-bottom: 1px solid var(--line); }
  .choices label { display: flex; align-items: center; gap: 0.5rem; }
  .choices label span { margin-left: auto; }
  .inset { padding-left: 1.5rem !important; }
  .off { opacity: 0.5; }
  .copies { display: flex; flex-wrap: wrap; gap: 0.4rem 1rem; }
  p { margin: 0; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  button:disabled { opacity: 0.45; cursor: default; }
</style>
