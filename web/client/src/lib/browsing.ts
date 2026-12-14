import { categories, category, muscle, muscleGroups, muscleNames, type MuscleGroup } from './training'

/**
 * The exercise list as the app narrows it: `ExerciseFilter`
 * (`HippoTrophy/Exercises/ExerciseFilter.swift`) — a search, a category, a
 * muscle and the user's own exercises, all at once.
 */

/** A muscle to narrow to, or the exercises filed under none. */
export type MuscleFilter = MuscleGroup | 'unfiled'

/** A category's name, or `''` for the exercises without one (`CategoryFilter.noCategoryID`). */
export type CategoryID = string

export interface Filter {
  query: string
  /** Absent for every category. */
  category?: CategoryID
  muscle?: MuscleFilter
  onlyOwn: boolean
}

export interface Browsable {
  name: string
  /** As the record has it; resolved here as the app resolves it. */
  categoryName?: string
  /** The main muscles' names, as the record has them. */
  muscleGroupNames: string[]
  own: boolean
}

export function categoryID(name: string | undefined): CategoryID {
  return category(name) ?? ''
}

/** The main muscles the app knows, unknown names dropped. */
export function mainMuscles(e: Browsable): MuscleGroup[] {
  return e.muscleGroupNames.map(muscle).filter((m): m is MuscleGroup => m != null)
}

export function muscleFilterName(m: MuscleFilter): string {
  return m === 'unfiled' ? 'No Muscle Group' : muscleNames[m]
}

export function isNarrowed(filter: Filter): boolean {
  return filter.query.trim() !== '' || filter.category != null || filter.muscle != null || filter.onlyOwn
}

export function apply<T extends Browsable>(filter: Filter, exercises: T[]): T[] {
  const query = filter.query.trim().toLocaleLowerCase()
  return exercises
    .filter((e) => {
      const muscles = mainMuscles(e)
      return (
        (!query || e.name.toLocaleLowerCase().includes(query)) &&
        (filter.category == null || categoryID(e.categoryName) === filter.category) &&
        (filter.muscle == null || (filter.muscle === 'unfiled' ? muscles.length === 0 : muscles.includes(filter.muscle))) &&
        (!filter.onlyOwn || e.own)
      )
    })
    .sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true, sensitivity: 'base' }))
}

/** The own-exercises button only where it can lead somewhere, or to turn it off again. */
export function offersOnlyOwn(filter: Filter, exercises: Browsable[]): boolean {
  return filter.onlyOwn || exercises.some((e) => e.own)
}

/** The categories worth a chip: those an exercise is in (of the own ones, while only those show), and the one picked. */
export function categoryOptions(filter: Filter, exercises: Browsable[]): CategoryID[] {
  const used = new Set(exercises.filter((e) => !filter.onlyOwn || e.own).map((e) => categoryID(e.categoryName)))
  return [...categories, ''].filter((id) => used.has(id) || id === filter.category)
}

/** The muscle menu: "No Muscle Group" first, where it is worth showing, then every muscle. */
export function muscleOptions(filter: Filter, exercises: Browsable[]): MuscleFilter[] {
  const unfiled = filter.muscle === 'unfiled' || exercises.some((e) => mainMuscles(e).length === 0)
  return [...(unfiled ? (['unfiled'] as const) : []), ...muscleGroups]
}

/** A category's colour, as the app tints it; none for "No Category". */
export const categoryTints: Record<string, string> = {
  Strength: '#34c759', Cardio: '#0a84ff', Mobility: '#ff9f0a', Isometrics: '#bf5af2',
}

/** How a photo is framed in its tile: the middle of the picture at `zoom`, as the app saves it. */
export interface Framing {
  x: number
  y: number
  zoom: number
}

export const centered: Framing = { x: 0.5, y: 0.5, zoom: 1 }

/**
 * `PhotoFraming.visibleRect`: the part of a photo `imageAspect` wide that a
 * frame `frameAspect` wide shows, as fractions of the photo — never past its
 * edges.
 */
export function visibleRect(framing: Framing, imageAspect: number, frameAspect: number) {
  const zoom = Math.min(Math.max(framing.zoom, 1), 4)
  let width = 1
  let height = 1
  if (imageAspect > frameAspect) width = frameAspect / imageAspect
  else height = imageAspect / frameAspect
  width /= zoom
  height /= zoom
  const x = Math.min(Math.max(framing.x - width / 2, 0), 1 - width)
  const y = Math.min(Math.max(framing.y - height / 2, 0), 1 - height)
  return { x, y, width, height }
}
