<script lang="ts">
  /** Asks who it is, for the sync server. The browser keeps the session; the password goes to the server and stays nowhere. */
  let { signIn }: {
    /** Signs in, or says why not. */
    signIn: (user: string, password: string) => Promise<string | undefined>
  } = $props()

  let user = $state('')
  let password = $state('')
  let busy = $state(false)
  let refusal = $state<string | undefined>()

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    busy = true
    refusal = await signIn(user.trim(), password)
    busy = false
  }
</script>

<form class="card stack" onsubmit={submit}>
  <h2>Sign In</h2>
  <label>
    <span class="muted small">User Name</span>
    <!-- svelte-ignore a11y_autofocus — the one thing on the page -->
    <input bind:value={user} name="username" autocomplete="username" autocapitalize="none" autocorrect="off" spellcheck="false" required autofocus />
  </label>
  <label>
    <span class="muted small">Password</span>
    <input bind:value={password} name="password" type="password" autocomplete="current-password" required />
  </label>
  {#if refusal}<p class="small" role="alert">⚠️ {refusal}</p>{/if}
  <button class="primary" disabled={busy}>{busy ? 'Signing In…' : 'Sign In'}</button>
  <p class="muted small">The user name and password of your HippoTrophy server, the same as in the iPhone app under Settings → Server.</p>
</form>

<style>
  form { max-width: 24rem; margin: 2rem auto 0; }
  label { display: flex; flex-direction: column; gap: 0.15rem; }
  input { font: inherit; font-size: 1.05rem; color: inherit; background: var(--fill); border: 0; border-radius: 6px; padding: 0.45rem 0.6rem; }
  input:focus-visible { outline: 2px solid var(--accent); outline-offset: 1px; }
  p { margin: 0; }
  .primary { background: var(--accent); color: #fff; font-weight: 600; padding: 0.5rem 0.75rem; }
  .primary:disabled { opacity: 0.45; cursor: default; }
</style>
