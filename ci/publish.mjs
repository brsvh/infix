import { spawn } from 'node:child_process';
import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';

const github = 'https://api.github.com/repos/brsvh/infix';
const storePath = /^\/nix\/store\/([0-9a-df-np-sv-z]{32})-[^/\s]+$/;
const narHash32 = /^sha256:([0-9a-df-np-sv-z]{52})$/;
const canonicalUint = /^(?:0|[1-9]\d*)$/;
const base64PublicKey = /^[A-Za-z0-9+/]{43}=$/;
const base64Signature = /^[A-Za-z0-9+/]{86}==$/;
const relativeNarUrl = /^[A-Za-z0-9._/-]+$/;
const nixBase32 = '0123456789abcdfghijklmnpqrsvwxyz';
const ed25519SpkiPrefix = Buffer.from('302a300506032b6570032100', 'hex');
const cacheProbeConcurrency = 16;
const networkCodes = new Set([
  'ECONNRESET',
  'ECONNREFUSED',
  'ETIMEDOUT',
  'EAI_AGAIN',
  'UND_ERR_CONNECT_TIMEOUT',
  'UND_ERR_HEADERS_TIMEOUT',
  'UND_ERR_BODY_TIMEOUT',
  'UND_ERR_SOCKET',
  'TimeoutError',
  'ERR_SSL_UNEXPECTED_EOF_WHILE_READING',
]);

function transientNixError(stderr) {
  // Nix reports these failures without an "error:" prefix.
  if (/^path '[^\n]+' (?:was modified!|is untrusted)/m.test(stderr)) {
    return false;
  }

  const errors = stderr.match(/^error: .*$(?:\n[ \t]+.*$)*/gm) ?? [];
  const permanent = new RegExp(
    [
      'certificate|signature|hash mismatch|corrupt',
      'permission denied|no space left|HTTP (?:error )?(?:401|403)\\b',
    ].join('|'),
    'i',
  );
  const transient = new RegExp(
    [
      'connection (?:reset|refused|timed out)|timeout was reached',
      'temporary failure in name resolution|unexpected eof while reading',
      'HTTP (?:error )?(?:408|429|5\\d\\d)\\b',
    ].join('|'),
    'i',
  );

  return (
    errors.length > 0
    && errors.every((error) => !permanent.test(error) && transient.test(error))
  );
}

async function retry(name, stage, operation) {
  for (let attempt = 0; ; attempt += 1) {
    try {
      return await operation();
    } catch (error) {
      if (!error.retryable || attempt === 5) {
        throw new Error(`${name}: ${stage}: ${error.message}`, {
          cause: error,
        });
      }

      console.warn(
        `${name}: ${stage}: ${error.message}; retry ${attempt + 1}/5 in 60s`,
      );
      await sleep(60000);
    }
  }
}

function networkFailure(context, error) {
  const aggregateCode = Array.isArray(error.cause?.errors)
    ? error.cause.errors.find(
        (cause) =>
          typeof cause?.code === 'string' && networkCodes.has(cause.code),
      )?.code
    : undefined;
  const code = error.cause?.code || aggregateCode || error.code;
  const type = typeof code === 'string' && code ? code : error.name;
  const failure = new Error(`${context}: ${type}`, {
    cause: error,
  });
  failure.retryable = networkCodes.has(type);
  return failure;
}

function retryableHttpStatus(status) {
  return (
    [
      408,
      429,
    ].includes(status)
    || (status >= 500 && status < 600)
  );
}

function parsePublicKey(value) {
  if (typeof value !== 'string') {
    throw new Error('Invalid cache public key');
  }

  const colon = value.indexOf(':');

  if (colon <= 0 || colon === value.length - 1) {
    throw new Error('Invalid cache public key');
  }

  const name = value.slice(0, colon);
  const encoded = value.slice(colon + 1);

  if (/\s/.test(name) || !base64PublicKey.test(encoded)) {
    throw new Error('Invalid cache public key');
  }

  const raw = Buffer.from(encoded, 'base64');

  if (raw.length !== 32) {
    throw new Error('Invalid cache public key');
  }

  return {
    name,
    key: crypto.createPublicKey({
      key: Buffer.concat([
        ed25519SpkiPrefix,
        raw,
      ]),
      format: 'der',
      type: 'spki',
    }),
  };
}

function nixBase32ToBuffer(input) {
  const length = Math.floor((input.length * 5) / 8);
  const output = Buffer.alloc(length);

  for (let index = 0; index < input.length; index += 1) {
    const digit = nixBase32.indexOf(input[input.length - 1 - index]);

    if (digit < 0) {
      throw new Error(`Invalid Nix base32 hash: ${input}`);
    }

    const bit = index * 5;
    const byteIndex = Math.floor(bit / 8);
    const shift = bit % 8;
    output[byteIndex] |= (digit << shift) & 0xff;
    const carry = digit >> (8 - shift);

    if (carry !== 0) {
      if (byteIndex + 1 >= length) {
        throw new Error(`Invalid Nix base32 hash: ${input}`);
      }

      output[byteIndex + 1] |= carry;
    }
  }

  return output;
}

function parseNarinfo(body, item) {
  const fields = Object.create(null);
  const sigs = [];

  for (const line of body.split(/\r?\n/)) {
    if (!line) {
      continue;
    }

    const separator = line.indexOf(':');

    if (separator <= 0) {
      throw new Error(`Invalid narinfo line for ${item}`);
    }

    const key = line.slice(0, separator);
    const rest = line.slice(separator + 1);

    if (rest.length > 0 && rest[0] !== ' ') {
      throw new Error(`Invalid narinfo line for ${item}`);
    }

    const value = rest.slice(1);

    if (key === 'Sig') {
      sigs.push(value);
      continue;
    }

    if (Object.hasOwn(fields, key)) {
      throw new Error(`Duplicate narinfo field ${key} for ${item}`);
    }

    fields[key] = value;
  }

  if (fields.StorePath !== item) {
    throw new Error(`Cache StorePath mismatch: ${item}`);
  }

  const hashMatch = narHash32.exec(fields.NarHash ?? '');

  if (!hashMatch) {
    throw new Error(`Invalid narinfo NarHash for ${item}`);
  }

  if (!canonicalUint.test(fields.NarSize ?? '')) {
    throw new Error(`Invalid narinfo NarSize for ${item}`);
  }

  const narSize = Number(fields.NarSize);

  if (!Number.isSafeInteger(narSize)) {
    throw new Error(`Invalid narinfo NarSize for ${item}`);
  }

  const url = fields.URL ?? '';

  if (
    !relativeNarUrl.test(url)
    || url
      .split('/')
      .some((segment) => !segment || segment === '.' || segment === '..')
  ) {
    throw new Error(`Invalid narinfo URL for ${item}`);
  }

  let fileSize = null;

  if (fields.FileSize !== undefined) {
    if (!canonicalUint.test(fields.FileSize)) {
      throw new Error(`Invalid narinfo FileSize for ${item}`);
    }

    fileSize = Number(fields.FileSize);

    if (!Number.isSafeInteger(fileSize)) {
      throw new Error(`Invalid narinfo FileSize for ${item}`);
    }
  }

  const references = fields.References
    ? fields.References.trim()
        .split(/\s+/)
        .filter(Boolean)
        .map((reference) => `/nix/store/${reference}`)
        .sort()
    : [];

  if (!references.every((reference) => storePath.test(reference))) {
    throw new Error(`Invalid narinfo References for ${item}`);
  }

  const digest = nixBase32ToBuffer(hashMatch[1]);

  return {
    narHash: fields.NarHash,
    sri: `sha256-${digest.toString('base64')}`,
    narSize,
    url,
    fileSize,
    references,
    sigs,
  };
}

function verifyNarinfo(info, item, expected, publicKey) {
  const actual = {
    narHash: info.sri,
    narSize: info.narSize,
    references: info.references,
  };
  const differences = Object.keys(expected).filter(
    (field) =>
      JSON.stringify(expected[field]) !== JSON.stringify(actual[field]),
  );

  if (differences.length > 0) {
    throw new Error(
      `Cache metadata mismatch: ${item}: ` + differences.join(', '),
    );
  }

  const fingerprint = Buffer.from(
    `1;${item};${info.narHash};${info.narSize};${info.references.join(',')}`,
  );
  const signed = info.sigs.some((entry) => {
    const colon = entry.indexOf(':');

    if (colon <= 0 || entry.slice(0, colon) !== publicKey.name) {
      return false;
    }

    const encoded = entry.slice(colon + 1);

    if (!base64Signature.test(encoded)) {
      return false;
    }

    const signature = Buffer.from(encoded, 'base64');

    if (signature.length !== 64) {
      return false;
    }

    return crypto.verify(null, fingerprint, publicKey.key, signature);
  });

  if (!signed) {
    throw new Error(`Cache signature verification failed: ${item}`);
  }
}

async function currentRevision(rev, token) {
  let response;
  let body;

  try {
    response = await fetch(`${github}/git/ref/heads/main`, {
      headers: {
        authorization: `Bearer ${token}`,
        'user-agent': 'infix-ci',
      },
      redirect: 'error',
      signal: AbortSignal.timeout(30000),
    });

    if (response.ok) {
      body = await response.text();
    } else {
      // An error-body transport failure must not override the HTTP status.
      await response.body?.cancel().catch(() => undefined);
    }
  } catch (error) {
    throw networkFailure('Cannot read main', error);
  }

  if (!response.ok) {
    const error = new Error(`GitHub returned HTTP ${response.status}`);
    error.retryable = retryableHttpStatus(response.status);
    throw error;
  }

  const head = JSON.parse(body)?.object?.sha;

  if (typeof head !== 'string' || !/^[0-9a-f]{40}$/.test(head)) {
    throw new Error('GitHub returned an invalid main revision');
  }

  return head === rev;
}

async function fetchAndVerifyNarinfo(
  cacheUrl,
  publicKey,
  item,
  expected,
  signal,
) {
  const match = storePath.exec(item);

  if (!match) {
    throw new Error(`Invalid store path: ${item}`);
  }

  let response;
  let body;

  try {
    response = await fetch(`${cacheUrl}/${match[1]}.narinfo`, {
      method: 'GET',
      headers: {
        'cache-control': 'no-cache',
        'user-agent': 'infix-ci',
      },
      redirect: 'error',
      signal: AbortSignal.any([
        signal,
        AbortSignal.timeout(30000),
      ]),
    });

    if (response.status === 200) {
      body = await response.text();
    } else {
      await response.body?.cancel().catch(() => undefined);
    }
  } catch (error) {
    throw networkFailure(`Cannot query cache for ${item}`, error);
  }

  if (response.status === 404) {
    return null;
  }

  if (response.status !== 200) {
    const error = new Error(
      `Cache returned HTTP ${response.status} for ${item}`,
    );
    error.retryable = retryableHttpStatus(response.status);
    throw error;
  }

  const info = parseNarinfo(body, item);
  verifyNarinfo(info, item, expected, publicKey);
  return {
    url: info.url,
    fileSize: info.fileSize,
  };
}

async function runPool(items, task, deadlineLabel, timeout = 5 * 60 * 1000) {
  if (items.length === 0) {
    return [];
  }

  const controller = new AbortController();
  const results = new Array(items.length);
  let next = 0;
  let firstError;

  const timer = setTimeout(() => {
    if (!firstError) {
      // A deadline alone does not establish a transient network failure.
      firstError = new Error(
        `${deadlineLabel} exceeded its ${timeout / 60000}m deadline`,
      );
      controller.abort();
    }
  }, timeout);

  async function worker() {
    while (!firstError) {
      const index = next;

      if (index >= items.length) {
        return;
      }

      next += 1;

      try {
        results[index] = await task(items[index], controller.signal);
      } catch (error) {
        if (!firstError) {
          firstError = error;
          controller.abort();
        }

        return;
      }
    }
  }

  const workers = Math.min(cacheProbeConcurrency, items.length);

  try {
    await Promise.all(
      Array.from(
        {
          length: workers,
        },
        worker,
      ),
    );
  } finally {
    clearTimeout(timer);
  }

  if (firstError) {
    throw firstError;
  }

  return results;
}

async function verifyCache(
  cacheUrl,
  publicKey,
  paths,
  source,
  timeout = 5 * 60 * 1000,
) {
  const results = await runPool(
    paths,
    (item, signal) =>
      fetchAndVerifyNarinfo(cacheUrl, publicKey, item, source[item], signal),
    'Cache verification',
    timeout,
  );
  const missing = [];
  const nars = new Map();

  for (let index = 0; index < paths.length; index += 1) {
    if (results[index] === null) {
      missing.push(paths[index]);
    } else {
      nars.set(paths[index], results[index]);
    }
  }

  return {
    missing,
    nars,
  };
}

async function checkNarObject(cacheUrl, item, nar, signal) {
  let response;

  try {
    response = await fetch(`${cacheUrl}/${nar.url}`, {
      method: 'HEAD',
      headers: {
        'accept-encoding': 'identity',
        'cache-control': 'no-cache',
        'user-agent': 'infix-ci',
      },
      redirect: 'error',
      signal: AbortSignal.any([
        signal,
        AbortSignal.timeout(30000),
      ]),
    });
    await response.body?.cancel().catch(() => undefined);
  } catch (error) {
    throw networkFailure(`Cannot query NAR for ${item}`, error);
  }

  if (response.status === 404) {
    throw new Error(`Cache is missing NAR for ${item}`);
  }

  if (response.status !== 200) {
    const error = new Error(
      `Cache returned HTTP ${response.status} for NAR of ${item}`,
    );
    error.retryable = retryableHttpStatus(response.status);
    throw error;
  }

  const lengthHeader = response.headers.get('content-length');

  if (
    nar.fileSize !== null
    && lengthHeader !== null
    && (!canonicalUint.test(lengthHeader)
      || Number(lengthHeader) !== nar.fileSize)
  ) {
    throw new Error(`Cache NAR size mismatch for ${item}`);
  }
}

async function verifyRootNars(cacheUrl, roots, nars, timeout = 5 * 60 * 1000) {
  await runPool(
    roots,
    (item, signal) => {
      const nar = nars.get(item);

      if (!nar) {
        throw new Error(`Missing verified narinfo for ${item}`);
      }

      return checkNarObject(cacheUrl, item, nar, signal);
    },
    'Root NAR verification',
    timeout,
  );
}

async function nix(args, paths, timeout = 5 * 60 * 1000) {
  const child = spawn(
    'nix',
    [
      '--log-format',
      'raw',
      ...args,
      '--stdin',
    ],
    {
      stdio: [
        'pipe',
        'pipe',
        'pipe',
      ],
    },
  );
  let stdout = '';
  let stderr = '';
  let inputError;
  let processError;
  let timedOut = false;
  let killTimer;

  function terminate() {
    if (killTimer) {
      return;
    }

    child.kill('SIGTERM');
    killTimer = setTimeout(() => child.kill('SIGKILL'), 5000);
  }

  child.stdout.setEncoding('utf8');
  child.stderr.setEncoding('utf8');
  child.stdout.on('data', (chunk) => {
    stdout += chunk;
  });
  child.stderr.on('data', (chunk) => {
    process.stderr.write(chunk);
    stderr += chunk;
  });

  const timer = setTimeout(() => {
    timedOut = true;
    terminate();
  }, timeout);
  const result = await new Promise((resolve) => {
    child.on('error', (error) => {
      processError = error;
    });
    child.on('close', (code, signal) => {
      resolve({
        code,
        signal,
      });
    });
    child.stdin.on('error', (error) => {
      inputError = error;

      if (error.code !== 'EPIPE') {
        terminate();
      }
    });
    child.stdin.end(`${paths.join('\n')}\n`);
  }).finally(() => {
    clearTimeout(timer);
    clearTimeout(killTimer);
  });

  if (timedOut) {
    // A deadline alone does not establish a transient network failure.
    throw new Error(`nix ${args[0]} exceeded its ${timeout / 60000}m deadline`);
  }

  if (processError) {
    throw processError;
  }

  if (inputError && (inputError.code !== 'EPIPE' || result.code === 0)) {
    throw new Error(`Cannot send store paths to Nix: ${inputError.code}`, {
      cause: inputError,
    });
  }

  if (result.code !== 0) {
    const error = new Error(
      `nix ${args[0]} failed (${
        result.signal ?? result.code
      }); see the preceding diagnostic`,
    );
    // Startup errors use 1; verification I/O failures use 4.  Composite
    // verification failures and interrupted processes must not be retried.
    const retryableStatus =
      result.code === 1
      || (args[0] === 'store' && args[1] === 'verify' && result.code === 4);
    error.retryable =
      !result.signal && retryableStatus && transientNixError(stderr);
    throw error;
  }

  return stdout;
}

function metadata(value, item) {
  if (
    !value
    || typeof value.narHash !== 'string'
    || !Number.isSafeInteger(value.narSize)
    || value.narSize < 0
    || !Array.isArray(value.references)
    || !value.references.every((reference) => storePath.test(reference))
  ) {
    throw new Error(`Invalid store path metadata: ${item}`);
  }

  return {
    narHash: value.narHash,
    narSize: value.narSize,
    references: [
      ...value.references,
    ].sort(),
  };
}

function affectedPackages(packages, packageNames, source, missing) {
  const missingSet = new Set(missing);
  const affected = [];

  for (const name of packageNames) {
    const visited = new Set();
    const queue = [
      ...packages[name],
    ];
    let hit = false;

    while (queue.length > 0 && !hit) {
      const item = queue.pop();

      if (visited.has(item)) {
        continue;
      }

      visited.add(item);

      if (missingSet.has(item)) {
        hit = true;
        break;
      }

      for (const reference of source[item].references) {
        if (!visited.has(reference)) {
          queue.push(reference);
        }
      }
    }

    if (hit) {
      affected.push(name);
    }
  }

  return affected;
}

function smallestRoot(roots, source) {
  return roots.reduce((smallest, root) =>
    source[root].narSize < source[smallest].narSize ? root : smallest,
  );
}

async function publish({ cache, packages, rev }) {
  if (
    process.env.HERCULES_CI_PROJECT_PATH !== 'github/brsvh/infix'
    || !/^[0-9a-f]{40}$/.test(rev ?? '')
    || cache?.url !== 'https://cache.bingshan.org'
    || !packages
    || typeof packages !== 'object'
    || Array.isArray(packages)
  ) {
    throw new Error('Invalid publication context');
  }

  const publicKey = parsePublicKey(cache.publicKey);
  const packageNames = Object.keys(packages).sort();

  if (
    packageNames.length === 0
    || !packageNames.every(
      (name) =>
        /^[a-z0-9-]+$/.test(name)
        && Array.isArray(packages[name])
        && packages[name].length > 0
        && packages[name].every((root) => storePath.test(root)),
    )
  ) {
    throw new Error('Invalid publication context');
  }

  const allRoots = [
    ...new Set(packageNames.flatMap((name) => packages[name])),
  ];

  let secrets;

  try {
    secrets = JSON.parse(
      await fs.readFile(process.env.HERCULES_CI_SECRETS_JSON, 'utf8'),
    );
  } catch (error) {
    throw new Error('Cannot read Effect credentials', {
      cause: error,
    });
  }

  const token = secrets?.git?.data?.token;

  if (typeof token !== 'string' || !token) {
    throw new Error('Missing GitHub credential');
  }

  if (
    !(await retry('packages', 'Check main', () => currentRevision(rev, token)))
  ) {
    console.log(`packages: skipped superseded main revision ${rev}`);
    return;
  }

  const source = JSON.parse(
    await nix(
      [
        'path-info',
        '--recursive',
        '--json',
        '--json-format',
        '1',
      ],
      allRoots,
    ),
  );
  const paths = Object.keys(source);

  if (
    !allRoots.every((root) => source[root])
    || !paths.every((item) => storePath.test(item))
  ) {
    throw new Error('packages: local closure is incomplete');
  }

  for (const item of paths) {
    source[item] = metadata(source[item], item);

    if (!source[item].references.every((reference) => source[reference])) {
      throw new Error(
        `packages: local closure is missing references of ${item}`,
      );
    }
  }

  const verification = [
    'store',
    'verify',
    '--sigs-needed',
    '1',
    '--store',
    cache.url,
    '--option',
    'narinfo-cache-negative-ttl',
    '0',
    '--option',
    'narinfo-cache-positive-ttl',
    '0',
    '--option',
    'trusted-public-keys',
    cache.publicKey,
  ];

  let directory;
  let uploadAttempted = false;
  let verifiedNars = new Map();
  const uploadedPackages = new Set();

  try {
    const current = await retry('packages', 'Publish cache', async () => {
      const { missing, nars } = await verifyCache(
        cache.url,
        publicKey,
        paths,
        source,
      );

      if (missing.length === 0) {
        verifiedNars = nars;
        return true;
      }

      if (!(await currentRevision(rev, token))) {
        return false;
      }

      if (!directory) {
        const netrc = secrets['public-cache']?.data?.netrc;

        if (typeof netrc !== 'string' || !netrc) {
          throw new Error('Missing public cache credential');
        }

        directory = await fs.mkdtemp(path.join(os.tmpdir(), 'infix-cache-'));
        await fs.writeFile(path.join(directory, 'netrc'), netrc, {
          mode: 0o600,
        });
      }

      const affected = affectedPackages(
        packages,
        packageNames,
        source,
        missing,
      );

      for (const name of affected) {
        uploadedPackages.add(name);
      }

      console.log(
        `packages: uploading ${missing.length} missing closure paths`
          + ` (${affected.join(', ')})`,
      );
      uploadAttempted = true;
      await nix(
        [
          'copy',
          '--to',
          `${cache.url}?compression=zstd`,
          '--option',
          'netrc-file',
          path.join(directory, 'netrc'),
        ],
        missing,
        60 * 60 * 1000,
      );
      return true;
    });

    if (!current) {
      console.log(`packages: skipped superseded main revision ${rev}`);
      return;
    }

    if (uploadAttempted) {
      await retry('packages', 'Verify published closure', async () => {
        const { missing, nars } = await verifyCache(
          cache.url,
          publicKey,
          paths,
          source,
        );

        if (missing.length > 0) {
          throw new Error(`Cache is still missing: ${missing.join(', ')}`);
        }

        verifiedNars = nars;
      });
    }

    await retry('packages', 'Verify root NARs', () =>
      verifyRootNars(cache.url, allRoots, verifiedNars),
    );

    // Recheck content on cache hits too: probe each uploaded package's smallest
    // root when an upload happened, or the smallest root overall on a full hit.
    const probeRoots = uploadAttempted
      ? [
          ...new Set(
            [
              ...uploadedPackages,
            ].map((name) => smallestRoot(packages[name], source)),
          ),
        ]
      : [
          smallestRoot(allRoots, source),
        ];

    await retry('packages', 'Download probe', () =>
      nix(verification, probeRoots, 15 * 60 * 1000),
    );
    console.log(
      `packages: cache closure verified (${paths.length} paths,`
        + ` ${packageNames.length} packages) for ${rev}`,
    );
  } finally {
    if (directory) {
      await fs.rm(directory, {
        recursive: true,
        force: true,
      });
    }
  }
}

try {
  await publish(JSON.parse(await fs.readFile(process.argv[2], 'utf8')));
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
