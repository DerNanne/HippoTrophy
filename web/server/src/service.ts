import { createServer, type Server } from 'node:http'
import type { AddressInfo } from 'node:net'
import { createApp, type App } from './app.ts'
import type { Settings } from './config.ts'
import { makeFolder } from './files.ts'
import { FolderLock, type LockTimes } from './lock.ts'

export interface Running {
  port: number
  app: App
  /** Stops answering and lets go of the data folder. */
  close(): Promise<void>
}

/** How long the server waits for a client, in milliseconds. */
export interface Patience {
  /** A connection on which nothing moves for this long is closed: a client that asked and then stopped reading. */
  silence: number
  /** A request has to have arrived whole within this. Ten minutes: a full document over a phone's worst reception. */
  request: number
}

export const patience: Patience = { silence: 2 * 60_000, request: 10 * 60_000 }

export interface StartOptions {
  lockTimes?: LockTimes
  patience?: Patience
  /** Another server took the data folder; this one has stopped. */
  onLost?: () => void
}

/**
 * Takes the data folder, makes the first account if there is none and one
 * is named in the environment, and listens. Throws `FolderInUse` when
 * another server runs on the folder.
 */
export async function start(settings: Settings, options: StartOptions = {}): Promise<Running> {
  const { config } = settings
  let server: Server | undefined
  let lock: FolderLock | undefined
  let closing: Promise<void> | undefined

  /** However often it is asked for, there is one closing, and everyone waits for that one: a second signal must not leave before the mark is gone. */
  function close(): Promise<void> {
    closing ??= (async () => {
      if (server?.listening) await stop(server)
      await lock?.release()
    })()
    return closing
  }

  await makeFolder(config.dataFolder)
  lock = await FolderLock.take(
    config.dataFolder,
    {
      onLost: () => {
        config.log('Another HippoTrophy server has taken this data folder. Stopping.')
        void close().then(() => options.onLost?.())
      },
      onWaiting: () => config.log('The data folder is marked as in use. Watching whether another server is running on it.'),
    },
    options.lockTimes,
  )
  try {
    const app = createApp(config)
    if ((await app.accounts.all()).length === 0) {
      if (settings.first) {
        await app.accounts.add(settings.first.name, settings.first.password)
        config.log(`Made the first user, ${settings.first.name}.`)
      } else {
        config.log('There is no user yet. Make one with: hippotrophy user add <name>')
      }
    }
    await app.accounts.prepare()
    const { silence, request } = options.patience ?? patience
    const listening = createServer({ requestTimeout: request }, app.handler)
    listening.timeout = silence
    server = listening
    await new Promise<void>((resolve, reject) => {
      listening.once('error', reject)
      listening.listen(settings.port, settings.host, () => resolve())
    })
    const { port } = listening.address() as AddressInfo
    config.log(`HippoTrophy server ${config.version} on ${settings.host}:${port}, data in ${config.dataFolder}.`)
    return { port, app, close }
  } catch (error) {
    await close()
    throw error
  }
}

/** Lets what is being answered finish, for a few seconds, and closes the rest. */
function stop(server: Server): Promise<void> {
  return new Promise((resolve) => {
    server.close(() => resolve())
    server.closeIdleConnections()
    setTimeout(() => server.closeAllConnections(), 5000).unref()
  })
}
