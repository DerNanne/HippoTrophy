import { AccountError, type Accounts } from './accounts.ts'

export interface Terminal {
  /** Somebody is typing: a new password is asked for twice. */
  interactive: boolean
  /** Asks for a password without showing it; from a pipe, the next line. */
  password(prompt: string): Promise<string>
  say(line: string): void
}

const usage = `hippotrophy user add <name>        make a user; asks for the password
hippotrophy user password <name>   give a user a new password; signs out its devices and browsers
hippotrophy user list              the users there are`

/**
 * What the one who runs the server does to its users. There is no signing up
 * and no web page for this: `docker compose exec web hippotrophy user add alex`.
 * Runs beside the server and writes the accounts it reads.
 */
export async function run(args: string[], accounts: Accounts, terminal: Terminal): Promise<number> {
  const [topic, verb, name, ...rest] = args
  try {
    if (topic === 'user' && verb === 'list' && name === undefined) {
      const all = await accounts.all()
      if (all.length === 0) terminal.say('There is no user yet.')
      for (const account of all) terminal.say(account.name)
      return 0
    }
    if (topic === 'user' && verb === 'add' && name !== undefined && rest.length === 0) {
      if (await accounts.named(name)) throw new AccountError('nameTaken', `There is a user ${name} already.`)
      const added = await accounts.add(name, await newPassword(terminal))
      terminal.say(`Made the user ${added.name}.`)
      return 0
    }
    if (topic === 'user' && verb === 'password' && name !== undefined && rest.length === 0) {
      const known = await accounts.named(name)
      if (!known) throw new AccountError('unknown', `There is no user ${name}.`)
      await accounts.setPassword(name, await newPassword(terminal))
      terminal.say(`${known.name} has a new password. Its devices and browsers are signed out.`)
      return 0
    }
  } catch (error) {
    if (!(error instanceof AccountError)) throw error
    terminal.say(error.message)
    return 1
  }
  terminal.say(usage)
  return 2
}

async function newPassword(terminal: Terminal): Promise<string> {
  const password = await terminal.password('Password: ')
  if (terminal.interactive && (await terminal.password('Once more: ')) !== password) {
    throw new AccountError('badPassword', 'The two are not the same. Nothing was changed.')
  }
  return password
}
