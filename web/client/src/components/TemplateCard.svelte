<script lang="ts">
  import type { SyncTemplate } from '../lib/sync'
  import { count, date } from '../lib/format'
  import { daysLeft } from '../lib/trash'

  /**
   * A template in Recently Deleted, with the two ways out: it is restored
   * before it is changed.
   */
  let { template, busy, onrestore, ondelete }: {
    template: SyncTemplate
    busy: boolean
    onrestore: () => void
    ondelete: () => void
  } = $props()
</script>

<article class="card stack">
  <div class="spread">
    <h2>{template.name || 'Template'}</h2>
    <div class="row">
      <button onclick={onrestore} disabled={busy}>Restore</button>
      <button class="danger" onclick={ondelete} disabled={busy}>Delete Now</button>
    </div>
  </div>
  {#if template.deletedAt}
    <p class="muted small">
      Deleted on {date(template.deletedAt)}, {count(daysLeft(template.deletedAt), 'day')} left. After that it is deleted for good.
      {#if template.plannedFor}It was planned for {date(template.plannedFor)}.{/if}
    </p>
  {/if}
  {#if template.notes}<p class="notes">{template.notes}</p>{/if}
  <ul>
    {#each template.exercises as entry, i (i)}
      <li class="spread">
        <span>{entry.exercise}</span>
        <span class="muted small">{entry.sets.length ? count(entry.sets.length, 'set') : ''}</span>
      </li>
    {:else}
      <li class="muted">No exercises.</li>
    {/each}
  </ul>
</article>

<style>
  p { margin: 0; }
  ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 0.4rem; }
  .notes { white-space: pre-line; }
  .danger { color: #ff3b30; }
  button:disabled { opacity: 0.45; cursor: default; }
</style>
