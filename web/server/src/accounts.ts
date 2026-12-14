import { randomBytes, randomUUID, scrypt, timingSafeEqual } from 'node:crypto'
import { join } from 'node:path'
import { makeFolder, readJSON, writeWhole } from './files.ts'

/** What a password costs to try. Kept with every hash, so it can rise without anyone signing up anew. */
export interface ScryptCost {
  N: number
  r: number
  p: number
}

/** 32 MiB for each try, three passes: one of the settings OWASP names for scrypt, and one a small container has room for. */
export const scryptCost: ScryptCost = { N: 2 ** 15, r: 8, p: 3 }

interface Password extends ScryptCost {
  salt: string
  hash: string
}

export interface Account {
  /** Never changes. The folder of the account's data is named after it, not after the login name. */
  id: string
  name: string
  password: Password
  /** Counts the passwords the account has had. A session signed in with an earlier one is void. */
  credentials: number
  createdAt: string
}

interface AccountsFile {
  version: 1
  accounts: Account[]
}

export type AccountProblem = 'badName' | 'nameTaken' | 'badPassword' | 'unknown'

export class AccountError extends Error {
  readonly problem: AccountProblem

  constructor(problem: AccountProblem, message: string) {
    super(message)
    this.problem = problem
  }
}

const validName = /^[A-Za-z0-9_-][A-Za-z0-9._-]{0,63}$/
export const longestName = 64
export const longestPassword = 1024

/** One login name, however its capitals are typed. */
function same(one: string, other: string): boolean {
  return one.toLowerCase() === other.toLowerCase()
}

function derive(password: string, salt: Buffer, cost: ScryptCost): Promise<Buffer> {
  return new Promise((resolve, reject) => {
    // NFKC, so that an ü typed on an iPhone and one typed on a Mac are the same password.
    scrypt(password.normalize('NFKC'), salt, 32, { N: cost.N, r: cost.r, p: cost.p, maxmem: 256 * cost.N * cost.r }, (error, key) =>
      error ? reject(error) : resolve(key),
    )
  })
}

/**
 * The logins, in accounts.json. There is no signing up: the one who runs the
 * server adds accounts with the `hippotrophy` command, which writes the same
 * file while the server runs. So nothing here is remembered between two
 * calls; the file is read each time.
 */
export class Accounts {
  private readonly folder: string
  private readonly path: string
  private readonly cost: ScryptCost
  private readonly now: () => Date
  /** Checked when the name is unknown, so that an unknown name takes as long as a wrong password. */
  private decoy: Promise<Password> | undefined
  /** One password at a time: each try takes its 32 MiB. */
  private trying: Promise<unknown> = Promise.resolve()

  constructor(folder: string, cost: ScryptCost, now: () => Date) {
    this.folder = folder
    this.path = join(folder, 'accounts.json')
    this.cost = cost
    this.now = now
  }

  async all(): Promise<Account[]> {
    const found = await readJSON(this.path)
    if (found === undefined) return []
    const file = found as AccountsFile
    if (file.version !== 1) throw new Error(`${this.path} was written by a newer HippoTrophy server.`)
    return file.accounts
  }

  async named(name: string): Promise<Account | undefined> {
    return (await this.all()).find((account) => same(account.name, name))
  }

  async withId(id: string): Promise<Account | undefined> {
    return (await this.all()).find((account) => account.id === id)
  }

  async add(name: string, password: string): Promise<Account> {
    if (!validName.test(name)) {
      throw new AccountError('badName', 'A user name holds letters, digits, dot, dash and underscore, up to 64 of them, and does not start with a dot.')
    }
    const accounts = await this.all()
    if (accounts.some((account) => same(account.name, name))) throw new AccountError('nameTaken', `There is a user ${name} already.`)
    const account: Account = {
      id: randomUUID(),
      name,
      password: await this.hashed(password),
      credentials: 1,
      createdAt: this.now().toISOString(),
    }
    await this.save([...accounts, account])
    return account
  }

  /** A new password signs out every device and browser of the account: their sessions are from the one before. */
  async setPassword(name: string, password: string): Promise<Account> {
    const accounts = await this.all()
    const account = accounts.find((one) => same(one.name, name))
    if (!account) throw new AccountError('unknown', `There is no user ${name}.`)
    const changed: Account = { ...account, password: await this.hashed(password), credentials: account.credentials + 1 }
    await this.save(accounts.map((one) => (one.id === account.id ? changed : one)))
    return changed
  }

  /** The account, if the name is one and the password is its password. */
  async verify(name: string, password: string): Promise<Account | undefined> {
    const account = await this.named(name)
    if (password.length > longestPassword) return undefined
    const stored = account?.password ?? (await this.theDecoy())
    const key = await this.oneAtATime(() => derive(password, Buffer.from(stored.salt, 'base64'), stored))
    const right = timingSafeEqual(key, Buffer.from(stored.hash, 'base64'))
    return account && right ? account : undefined
  }

  private async hashed(password: string): Promise<Password> {
    if (password.length === 0 || password.length > longestPassword) {
      throw new AccountError('badPassword', `A password has 1 to ${longestPassword} characters.`)
    }
    const salt = randomBytes(16)
    const key = await this.oneAtATime(() => derive(password, salt, this.cost))
    return { ...this.cost, salt: salt.toString('base64'), hash: key.toString('base64') }
  }

  /**
   * Makes the stand-in hash that a name nobody has is checked against. Done
   * before the server listens, the first such name after a start takes no
   * longer than any other.
   */
  async prepare(): Promise<void> {
    await this.theDecoy()
  }

  private theDecoy(): Promise<Password> {
    this.decoy ??= this.hashed(randomBytes(24).toString('base64'))
    return this.decoy
  }

  private oneAtATime<Result>(task: () => Promise<Result>): Promise<Result> {
    const result = this.trying.then(task)
    this.trying = result.then(
      () => undefined,
      () => undefined,
    )
    return result
  }

  private async save(accounts: Account[]): Promise<void> {
    const file: AccountsFile = { version: 1, accounts }
    await makeFolder(this.folder)
    await writeWhole(this.path, JSON.stringify(file, null, 2) + '\n')
  }
}
