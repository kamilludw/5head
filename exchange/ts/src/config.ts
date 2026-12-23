function required(name: string): string {
  const value = process.env[name]
  if (value === undefined || value === '') throw new Error(`${name} is not set`)
  return value
}

export const config = {
  port: Number(process.env.PORT ?? 8080),
  databaseUrl: required('DATABASE_URL'),
  authSecret: required('AUTH_SECRET'),
  poolSize: Number(process.env.POOL_SIZE ?? 16),
}
