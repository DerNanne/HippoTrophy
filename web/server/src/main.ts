import { AccountError } from './accounts.ts'
import { fromEnvironment } from './config.ts'
import { FolderInUse } from './lock.ts'
import { start } from './service.ts'

// The server, from the environment. `npm run dev` runs this file as it is;
// the image runs what `npm run build` makes of it.
try {
  const settings = await fromEnvironment(process.env)
  const running = await start(settings, { onLost: () => process.exit(1) })
  const stop = (): void => {
    void running.close().then(() => process.exit(0))
  }
  process.on('SIGTERM', stop)
  process.on('SIGINT', stop)
} catch (error) {
  console.error(error instanceof FolderInUse || error instanceof AccountError ? error.message : error)
  process.exit(1)
}
