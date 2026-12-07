import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { pathToFileURL } from 'node:url';

const productionBase = '8bd297a1456ce2b9994b708268a5a860c06437a2';
const firstFreemiumVersion = '20261130125632';

export function releaseManifest({ cwd = process.cwd(), revision = 'HEAD' } = {}) {
  const git = args => execFileSync('git', args, { cwd, windowsHide: true });
  const commit = git(['rev-parse', '--verify', '--end-of-options', revision + '^{commit}']).toString().trim();
  git(['merge-base', '--is-ancestor', productionBase, commit]);
  const range = productionBase + '...' + commit;
  const digest = path => createHash('sha256').update(git(['show', commit + ':' + path])).digest('hex');
  const migrations = [];
  const versions = new Set();
  for (const line of git(['diff','--no-renames','--name-status',range,'--','supabase/migrations/']).toString().trimEnd().split(/\r?\n/)) {
    if (!line) continue;
    const match = /^A\tsupabase\/migrations\/(\d{14})_[a-z0-9_]+\.sql$/.exec(line);
    if (!match) throw Error('A release must not rewrite the historical migration inventory');
    const version = match[1];
    if (version < firstFreemiumVersion) throw Error('Release migration precedes the Freemium inventory: ' + version);
    if (versions.has(version)) throw Error('Duplicate migration version: ' + version);
    versions.add(version);
    const path = line.slice(2);
    migrations.push({ version, path, sha256: digest(path) });
  }
  migrations.sort((a,b) => a.version.localeCompare(b.version));
  const changedFunctionFiles = git(['diff','--no-renames','--name-status',range,'--','supabase/functions/']).toString()
    .trimEnd().split(/\r?\n/).filter(Boolean).map(line => {
      const [change,path] = line.split('\t');
      if (!/^[AMDT]$/.test(change) || !/^supabase\/functions\/[\w/.-]+$/.test(path)) {
        throw Error('Unexpected function path in release');
      }
      return { change, path, sha256: change === 'D' ? null : digest(path) };
    });
  const functionNames = [...new Set(changedFunctionFiles.map(file => file.path.split('/')[2]))].filter(name => name !== '_shared').sort();
  return { base: productionBase, commit, migrations, functionNames, changedFunctionFiles };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const revision = process.argv[2] || 'HEAD';
  process.stdout.write(JSON.stringify(releaseManifest({ revision }), null, 2) + '\n');
}
