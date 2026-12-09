#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 || -z $1 ]]; then
  printf 'Usage: %s EMAIL\n' "$0" >&2
  exit 1
fi

for dependency in node psql; do
  if ! command -v "$dependency" >/dev/null 2>&1; then
    printf 'Error: %s must be installed and on PATH.\n' "$dependency" >&2
    exit 1
  fi
done

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
exec node - "$repo_root/backend/package.json" "$1" <<'NODE'
const { createRequire } = require('node:module');
const { randomBytes } = require('node:crypto');
const { spawnSync } = require('node:child_process');

const email = process.argv[3];
if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
  console.error('Error: supply an email address.');
  process.exit(1);
}

let bcrypt;
try {
  bcrypt = createRequire(process.argv[2])('bcrypt');
} catch (error) {
  console.error('Error: cannot load bcrypt. Run npm --prefix backend ci.');
  console.error(error.message);
  process.exit(1);
}

const password = randomBytes(12).toString('base64url');
const passwordHash = bcrypt.hashSync(password, 10);
// An explicit service is mandatory: libpq fails if it cannot find the profile.
// -X ignores psql startup files; -w fails rather than prompting for a DB password.
const result = spawnSync('psql', [
  '-X', '-w', '--dbname=service=prod-micfinder',
  '--set=ON_ERROR_STOP=1', '--quiet',
  `--set=email=${email}`, `--set=password_hash=${passwordHash}`,
], {
  input: `INSERT INTO public.app_user (email, full_name, password_hash, password_reset_required)
VALUES (:'email', :'email', :'password_hash', false);\n`,
  encoding: 'utf8',
  stdio: ['pipe', 'pipe', 'inherit'],
});

if (result.error || result.status !== 0) {
  if (result.error) console.error(result.error.message);
  console.error('Error: user creation failed. Check the prod-micfinder PostgreSQL service and database error above.');
  process.exit(1);
}

console.log(`Created user: ${email}`);
console.log(`Password: ${password}`);
NODE
