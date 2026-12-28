<script lang="ts">
  import type { ExerciseRecord } from '../lib/backup'
  import {
    candidatesOf, catalogsAnswer, catalogText, ownText, questionText, reasonText, refusal, suggestedName, type Answer, type ImportChoice, type ImportPlan, type Item,
  } from '../lib/importPlan'
  import { muscle, muscleNames } from '../lib/training'

  /**
   * What the import does with the exercises of the file that are not simply
   * new or the same, as Review in the app's Import Backup: what somebody has
   * to say first, with nothing picked, and below it what happens to the rest.
   */
  let { plan, choice = $bindable(), busy }: { plan: ImportPlan; choice: ImportChoice; busy: boolean } = $props()

  const items = $derived(plan.items.filter(({ comes }) => ['catalog', 'own', 'merge', 'another'].includes(comes)))
  const picked = (id: string): Record<string, string> | undefined => {
    const answer = choice.answers?.[id]
    return typeof answer === 'object' ? answer : undefined
  }
  const answer = (id: string, given: Answer) => (choice.answers = { ...choice.answers, [id]: given })
  const keep = (id: string, keeps: boolean) => (choice.keepsOwn = [...(choice.keepsOwn ?? []).filter((other) => other !== id), ...(keeps ? [id] : [])])

  function rename(id: string, name: string | undefined) {
    const { [id]: _, ...others } = choice.renames ?? {}
    choice.renames = name === undefined ? others : { ...others, [id]: name }
  }

  const filed = ({ category, muscleGroupNames, secondaryMuscleGroupNames = [] }: Omit<ExerciseRecord, 'photo'>) => {
    const names = (raw: string[]) => raw.flatMap((name) => muscle(name) ?? []).map((group) => muscleNames[group]).join(', ')
    const secondary = names(secondaryMuscleGroupNames)
    return [category || 'No category', names(muscleGroupNames) || 'no muscle groups', ...(secondary ? [`secondary: ${secondary}`] : [])].join(' · ')
  }
  const logs = ({ tracksSets, fields }: Pick<Item['record'], 'tracksSets' | 'fields'>) => `${tracksSets ? 'sets' : 'no sets'} · ${fields.map(({ label }) => label).join(', ')}`
</script>

{#each plan.questions as question (question.id)}
  {@const chosen = picked(question.id)}
  <fieldset disabled={busy}>
    <legend>{question.name}</legend>
    <p>{questionText(question)}</p>
    <label>
      <input type="radio" name={question.id} checked={chosen !== undefined} onchange={() => answer(question.id, catalogsAnswer(question))} />
      <span>Use the catalog exercise <span class="muted">{catalogText(question)}</span></span>
    </label>
    {#if chosen}
      {#each question.fields.filter(({ candidates }) => candidates.length > 1) as field (field.id)}
        <label class="field">
          {field.label} becomes
          <select value={chosen[field.id] ?? ''} onchange={(event) => answer(question.id, { ...chosen, [field.id]: event.currentTarget.value })} aria-label="What {field.label} becomes">
            {#if chosen[field.id] === undefined}<option value="" disabled>Choose…</option>{/if}
            {#each candidatesOf(question, field, chosen) as { key, label } (key)}<option value={key}>{label}</option>{/each}
          </select>
        </label>
      {/each}
    {/if}
    <label>
      <input type="radio" name={question.id} checked={choice.answers?.[question.id] === 'own'} onchange={() => answer(question.id, 'own')} />
      <span>Keep it as my own exercise <span class="muted">{ownText(question)}</span></span>
    </label>
  </fieldset>
{/each}

{#each items as item (item.id)}
  <fieldset disabled={busy}>
    <legend>{item.record.name}</legend>
    {#if item.comes === 'catalog'}
      <p class="muted">Catalog: {filed(item.here.exercise)}<br />File: {filed(item.record)}</p>
      <label>
        <input type="radio" name={item.id} checked={!choice.keepsOwn?.includes(item.id)} onchange={() => keep(item.id, false)} />
        <span>Use the catalog exercise <span class="muted">Its details stay the catalog's</span></span>
      </label>
      <label>
        <input type="radio" name={item.id} checked={choice.keepsOwn?.includes(item.id)} onchange={() => keep(item.id, true)} />
        <span>Keep it as my own exercise <span class="muted">With the file's details</span></span>
      </label>
    {:else if item.comes === 'own'}
      <p>It comes in as an exercise of your own, next to the catalog's. <span class="muted">{reasonText(item.reason, item.here.exercise.name, true)}</span></p>
    {:else if item.comes === 'another'}
      <p>It comes in as “{item.becomes}”. <span class="muted">{reasonText(item.reason, item.here.exercise.name, false)}</span></p>
    {:else if item.comes === 'merge'}
      {@const name = choice.renames?.[item.id]}
      {@const problem = name === undefined ? undefined : refusal(plan, choice, item.id, name)}
      <p class="muted">Mine: {logs(item.here.exercise)}<br />File: {logs(item.record)}</p>
      <label>
        <input type="radio" name={item.id} checked={name === undefined} onchange={() => rename(item.id, undefined)} />
        <span>Merge into mine <span class="muted">Yours gains the fields it lacks</span></span>
      </label>
      <label>
        <input type="radio" name={item.id} checked={name !== undefined} onchange={() => rename(item.id, suggestedName(plan, choice, item))} />
        <span>Import under another name <span class="muted">Both exist afterwards</span></span>
      </label>
      {#if name !== undefined}
        <label class="field">
          New name <input type="text" value={name} oninput={(event) => rename(item.id, event.currentTarget.value)} aria-invalid={!!problem} />
        </label>
        {#if problem}<p role="alert">⚠️ {problem}</p>{/if}
      {/if}
    {/if}
  </fieldset>
{/each}

<style>
  fieldset { border: 1px solid var(--line); border-radius: 10px; padding: 0.5rem 0.9rem 0.7rem; margin: 0; min-width: 0; display: flex; flex-direction: column; gap: 0.45rem; }
  legend { font-weight: 600; padding: 0 0.3rem; margin-left: -0.3rem; }
  p { margin: 0; }
  label { display: flex; align-items: baseline; gap: 0.5rem; }
  label .muted { display: block; }
  .field { padding-left: 1.6rem; flex-wrap: wrap; }
  select, input[type='text'] {
    font: inherit; color: inherit; background: var(--fill); border: 1px solid transparent; border-radius: 6px; padding: 0.3rem 0.5rem; min-width: 0;
  }
</style>
