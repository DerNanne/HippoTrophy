<script lang="ts">
  import { onDestroy } from 'svelte'
  import type { SyncGym, SyncMachine, SyncOperation } from '../lib/sync'
  import { sameGym, type Contents } from '../lib/contents'
  import { exerciseKey } from '../lib/training'
  import { afterSaving, leave, saving, type Save } from '../lib/saving.svelte'
  import { go, href } from '../lib/route.svelte'
  import SaveProblem from '../components/SaveProblem.svelte'

  /**
   * The gyms and the machines standing in them: each to add, rename or
   * delete, and which machines stand where. A rename reaches every workout trained there; a delete leaves the
   * workouts, without the gym or machine.
   */
  let { contents, selected, save }: {
    /** The same, to look up and to change. */
    contents: Contents
    /** `gym:<name>`, `machine:<name>`, `new-gym` or `new-machine`. */
    selected?: string
    save: Save
  } = $props()

  const busy = $derived(saving.busy)
  const byName = (a: { name: string }, b: { name: string }) => a.name.localeCompare(b.name, undefined, { numeric: true })
  const gyms = $derived([...contents.gyms.values()].sort(byName))
  const machines = $derived([...contents.machines.values()].sort(byName))

  const kind = $derived(selected?.startsWith('machine') || selected === 'new-machine' ? 'machine' : 'gym')
  const isNew = $derived(selected === 'new-gym' || selected === 'new-machine')
  const name = $derived(selected?.replace(/^(gym|machine):/, '') ?? '')
  const gym = $derived(kind === 'gym' && !isNew ? (contents.gyms.get(exerciseKey(name)) ?? (selected ? undefined : gyms[0])) : undefined)
  const machine = $derived(kind === 'machine' && !isNew ? contents.machines.get(exerciseKey(name)) : undefined)

  // The draft of whatever is open, replaced when another is picked or it changes.
  let draftName = $state('')
  let draftMachines = $state<string[]>([])
  $effect(() => {
    draftName = isNew ? '' : (gym?.name ?? machine?.name ?? '')
    draftMachines = gym ? [...gym.machines] : []
  })
  const draftGym = $derived<SyncGym>({ name: draftName.trim(), machines: draftMachines })
  const dirty = $derived(
    isNew ? draftName.trim() !== '' : kind === 'gym' ? !!gym && !sameGym(draftGym, gym) : !!machine && draftName.trim() !== machine.name,
  )
  $effect(() => {
    saving.dirty = dirty
  })
  onDestroy(() => (saving.dirty = false))
  const taken = $derived.by(() => {
    const key = exerciseKey(draftName)
    const own = isNew ? undefined : exerciseKey((gym ?? machine)?.name ?? '')
    const names = kind === 'gym' ? contents.gyms : contents.machines
    return key !== '' && key !== own && names.has(key)
  })

  function link(event: MouseEvent, to: string) {
    leave(event)
    if (event.defaultPrevented) return
    event.preventDefault()
    saving.dirty = false
    go({ page: 'gyms', id: to })
  }

  async function change(operations: SyncOperation[], to?: string) {
    if (!(await save(operations))) return
    saving.dirty = false
    go({ page: 'gyms', id: to })
  }

  function saveGym() {
    const next = draftGym
    change([gym ? { op: 'putGym', gym: next, base: gym } : { op: 'putGym', gym: next }], `gym:${next.name}`)
  }

  function saveMachine() {
    const next: SyncMachine = { name: draftName.trim() }
    change([machine ? { op: 'putMachine', machine: next, base: machine } : { op: 'putMachine', machine: next }], `machine:${next.name}`)
  }

  function deleteGym() {
    if (!gym || !confirm(`Delete ${gym.name}? The workouts trained there keep everything but the gym.`)) return
    change([{ op: 'deleteGym', base: gym }])
  }

  function deleteMachine() {
    if (!machine || !confirm(`Delete ${machine.name}? The exercises done at it keep everything but the machine.`)) return
    change([{ op: 'deleteMachine', base: machine }])
  }

  function toggle(m: string) {
    const key = exerciseKey(m)
    draftMachines = draftMachines.some((d) => exerciseKey(d) === key) ? draftMachines.filter((d) => exerciseKey(d) !== key) : [...draftMachines, m]
  }

  function standsIn(m: SyncMachine): string {
    const names = gyms.filter((g) => g.machines.some((n) => exerciseKey(n) === exerciseKey(m.name))).map((g) => g.name)
    return names.length ? `Stands in ${names.join(', ')}.` : 'Stands in no gym.'
  }
</script>

<div class="split">
  <aside class="stack">
    {#each [['gym', 'Gyms', gyms], ['machine', 'Machines', machines]] as const as [k, title, list] (k)}
      <div class="card">
        <div class="spread heading">
          <h3>{title}</h3>
          <a class="button" href={href({ page: 'gyms', id: `new-${k}` })} onclick={(e) => link(e, `new-${k}`)}>New</a>
        </div>
        <ul class="plain">
          {#each list as item (item.name)}
            {@const current = !isNew && kind === k && exerciseKey(item.name) === exerciseKey((gym ?? machine)?.name ?? '')}
            <li>
              <a class="item" href={href({ page: 'gyms', id: `${k}:${item.name}` })} onclick={(e) => link(e, `${k}:${item.name}`)} aria-current={current ? 'true' : undefined}>
                <span>
                  {item.name}
                </span>
                {#if 'machines' in item}<span class="muted small">{item.machines.length || ''}</span>{/if}
              </a>
            </li>
          {:else}
            <li class="muted small">None yet.</li>
          {/each}
        </ul>
      </div>
    {/each}
  </aside>

  <div class="stack">
    <SaveProblem />
    {#if isNew || gym || machine}
      <article class="card stack">
        <div class="spread">
          <h2>{isNew ? (kind === 'gym' ? 'New Gym' : 'New Machine') : (gym ?? machine)!.name}</h2>
          {#if !isNew}
            <button class="danger" onclick={kind === 'gym' ? deleteGym : deleteMachine} disabled={busy}>Delete</button>
          {/if}
        </div>
        <label>
          <span class="muted small">Name</span>
          <input bind:value={draftName} placeholder="Name" />
        </label>
        {#if taken}<p class="small">⚠️ There is one of that name already.</p>{/if}

        {#if kind === 'gym'}
          <div>
            <span class="muted small">Machines standing here</span>
            {#each machines as m (m.name)}
              <label class="check">
                <input type="checkbox" checked={draftMachines.some((d) => exerciseKey(d) === exerciseKey(m.name))} onchange={() => toggle(m.name)} />
                {m.name}
              </label>
            {:else}
              <p class="muted small">No machines yet; add them under Machines.</p>
            {/each}
          </div>
        {:else if machine}
          <p class="muted small">
            {standsIn(machine)} Which gyms it stands in, the gyms say.
          </p>
        {/if}

        <div class="row">
          <button class="primary" onclick={kind === 'gym' ? saveGym : saveMachine} disabled={busy || !dirty || !draftName.trim() || taken}>
            {busy ? 'Saving…' : isNew ? 'Add' : 'Save'}
          </button>
          <span class="muted small">{afterSaving}</span>
        </div>
      </article>
    {:else}
      <p class="muted">Pick a gym or a machine.</p>
    {/if}
  </div>
</div>

<style>
  .split { display: grid; grid-template-columns: minmax(16rem, 22rem) 1fr; gap: 1rem; align-items: start; }
  .heading { align-items: center; margin-bottom: 0.5rem; }
  .plain { list-style: none; margin: 0; padding: 0; }
  .item { display: flex; justify-content: space-between; gap: 1rem; padding: 0.45rem 0.75rem; border-radius: 10px; text-decoration: none; }
  .item:hover, .item[aria-current='true'] { background: var(--fill); }
  .item[aria-current='true'] { font-weight: 600; }
  .button { background: var(--fill); border-radius: 8px; padding: 0.35rem 0.75rem; text-decoration: none; }
  label { display: flex; flex-direction: column; gap: 0.15rem; }
  label.check { flex-direction: row; align-items: center; gap: 0.5rem; padding: 0.2rem 0; }
  input:not([type='checkbox']) {
    font: inherit; color: inherit; background: var(--fill); border: 0; border-radius: 6px; padding: 0.35rem 0.5rem; font-size: 1.05rem;
  }
  .danger { color: #ff3b30; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; }
  button:disabled { opacity: 0.45; cursor: default; }
  @media (max-width: 760px) { .split { grid-template-columns: 1fr; } }
</style>
