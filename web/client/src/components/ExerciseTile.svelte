<script lang="ts">
  import { centered, categoryTints, visibleRect, type Framing } from '../lib/browsing'
  import { pictogram } from '../lib/pictograms'

  /**
   * An exercise's picture, 3 : 2, as the app's list shows it: the pictogram
   * of a catalog exercise, the photo of an own one in the part its framing
   * says, and for an own one without, its initial in its category's colour.
   */
  let { catalogKey, photo, framing, name, category, width = 48 }: {
    catalogKey?: string
    /** The photo's bytes from the backup, or its address on the server. */
    photo?: Uint8Array | string
    framing?: Framing
    name: string
    category?: string
    width?: number
  } = $props()

  const height = $derived(Math.round((width * 2) / 3))
  let made = $state<string | undefined>()
  $effect(() => {
    if (!photo || typeof photo === 'string') return
    const address = URL.createObjectURL(new Blob([photo as BlobPart]))
    made = address
    return () => {
      URL.revokeObjectURL(address)
      made = undefined
    }
  })
  /** An address that gave no picture: the initial stands in for it. */
  let failed = $state<string | undefined>()
  const url = $derived(typeof photo === 'string' ? (photo === failed ? undefined : photo) : made)
  let aspect = $state<number | undefined>()
  const rect = $derived(aspect ? visibleRect(framing ?? centered, aspect, 3 / 2) : undefined)
  /** A catalog exercise the app has no pictogram for is drawn like an own one. */
  const drawn = $derived(catalogKey != null ? pictogram(catalogKey) : undefined)
</script>

<span class="tile" class:light={catalogKey != null} style:width="{width}px" style:height="{height}px" aria-hidden="true">
  {#if drawn}
    <img src={drawn} alt="" />
  {:else if url}
    <img
      class="photo"
      src={url}
      alt=""
      loading="lazy"
      onerror={() => (failed = url)}
      onload={(e) => { const img = e.currentTarget as HTMLImageElement; aspect = img.naturalWidth / Math.max(img.naturalHeight, 1) }}
      style:visibility={rect ? 'visible' : 'hidden'}
      style:width="{rect ? 100 / rect.width : 100}%"
      style:height="{rect ? 100 / rect.height : 100}%"
      style:left="{rect ? (-rect.x / rect.width) * 100 : 0}%"
      style:top="{rect ? (-rect.y / rect.height) * 100 : 0}%"
    />
  {:else}
    <span class="initial" style:color={(category && categoryTints[category]) || 'var(--muted)'} style:font-size="{height * 0.5}px">
      {name.trim().charAt(0).toLocaleUpperCase()}
    </span>
  {/if}
</span>

<style>
  .tile {
    position: relative; display: inline-flex; align-items: center; justify-content: center; flex: none;
    overflow: hidden; border-radius: 6px; background: var(--fill);
  }
  /* Drawn for a light ground, so the tile stays light in dark mode, as in the app. */
  .light { background: #f5f5f5; }
  img { width: 100%; height: 100%; object-fit: contain; }
  .photo { position: absolute; max-width: none; object-fit: fill; }
  .initial { font-weight: 600; line-height: 1; }
</style>
