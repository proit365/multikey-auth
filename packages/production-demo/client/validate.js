'use strict';

const crypto = require('crypto');
const fs = require('fs');
const http = require('http');
const {
  MkapClient,
  NodeHttpTransport,
  encodeBase64Url
} = require('@proit365/multikey-auth');

const baseUri = process.env.MKAP_BASE_URI || 'https://mkap.local:8443';
const statePath = process.env.MKAP_VALIDATION_STATE || '/tmp/mkap-validation-state.json';
const challengeLifetime = Number(process.env.MKAP_CHALLENGE_LIFETIME_SECONDS || 5);
const challengeLimit = Number(process.env.MKAP_CHALLENGE_RATE_LIMIT || 15);
const exportPath = process.env.MKAP_EXPORT_PATH
  || '/var/lib/mkap-exports/client-export.protected.json';
const wrappingKeyPath = process.env.MKAP_EXPORT_WRAPPING_KEY_FILE
  || '/run/secrets/mkap_export_wrapping_key';

function assert(condition, message) {
  if (!condition) {
    throw new Error(message);
  }
}

function loadState() {
  if (!fs.existsSync(statePath)) {
    return { sensitiveValues: [], authenticatedInstances: [] };
  }
  return JSON.parse(fs.readFileSync(statePath, 'utf8'));
}

function saveState(state) {
  fs.writeFileSync(statePath, JSON.stringify(state), { mode: 0o600 });
}

function addSensitiveValue(state, value) {
  if (typeof value === 'string' && value.length > 0) {
    state.sensitiveValues.push(value);
  }
}

function getWrappingKey() {
  const hex = fs.readFileSync(wrappingKeyPath, 'utf8').trim();
  assert(/^[0-9a-f]{64}$/i.test(hex), 'Mounted export wrapping key has an invalid format.');
  return Buffer.from(hex, 'hex');
}

function clientConfig(uri) {
  return {
    baseUri: uri,
    clientId: 'CLIENT_001',
    poolVersion: 1,
    identifierLength: 6,
    identifierAlphabet: 'abcdefghijklmnopqrstuvwxyz0123456789',
    protectedExportPath: exportPath,
    exportWrappingKey: getWrappingKey(),
    exportWrappingKeyVersion: 1
  };
}

function trackedTransport(state, options) {
  const settings = options || {};
  const transport = new NodeHttpTransport({ requireHttps: true });

  return {
    async send(request) {
      const copy = {
        method: request.method,
        url: request.url,
        headers: Object.assign({}, request.headers || {}),
        body: Buffer.isBuffer(request.body)
          ? Buffer.from(request.body)
          : Buffer.from(request.body || '', 'utf8')
      };
      const isChallenge = copy.url.endsWith('/v1/auth/challenges');
      const isProtected = copy.url.endsWith('/api/protected');

      if (settings.invalidProof && isProtected) {
        copy.headers['X-MKAP-Proof'] = encodeBase64Url(Buffer.alloc(32));
      }

      if (isProtected && copy.headers['X-MKAP-Proof']) {
        addSensitiveValue(state, copy.headers['X-MKAP-Proof']);
      }

      if (isProtected && settings.concurrentReplay) {
        const replayCount = 16;
        const replayResponses = await Promise.all(
          Array.from({ length: replayCount }, () => transport.send(copy))
        );
        state.concurrentReplayStatuses = replayResponses.map((item) => item.statusCode).sort();
        const accepted = replayResponses.find((item) => item.statusCode === 200);
        const acceptedCount = replayResponses.filter((item) => item.statusCode === 200).length;
        assert(acceptedCount === 1, `Concurrent proof burst expected one HTTP 200, received ${acceptedCount}.`);
        assert(
          replayResponses.every((item) => item.statusCode === 200 || item.statusCode === 409),
          `Concurrent proof burst returned unexpected statuses ${JSON.stringify(state.concurrentReplayStatuses)}.`
        );
        assert(accepted, 'No concurrent proof was accepted.');
        return recordAuthenticatedResponse(state, copy, accepted);
      }

      const response = await transport.send(copy);
      if (isChallenge && response.body.length > 0) {
        addSensitiveValue(state, response.body.toString('utf8'));
      }

      if (isProtected && response.statusCode === 200) {
        return recordAuthenticatedResponse(state, copy, response);
      }

      return response;
    }
  };
}

function recordAuthenticatedResponse(state, request, response) {
  const payload = JSON.parse(response.body.toString('utf8'));
  assert(payload.authenticated === true, 'Protected endpoint did not confirm authentication.');
  assert(typeof payload.instance === 'string', 'Protected endpoint omitted its instance identity.');
  state.authenticatedInstances.push(payload.instance);
  state.successfulRequest = {
    method: request.method,
    url: request.url,
    headers: request.headers,
    bodyBase64: request.body.toString('base64')
  };
  state.successInstance = payload.instance;
  return response;
}

function createClient(state, options) {
  const wrappingKey = getWrappingKey();
  addSensitiveValue(state, wrappingKey.toString('hex'));
  const client = new MkapClient(
    clientConfig(baseUri),
    trackedTransport(state, options)
  );
  for (const secret of client.pool.secrets.values()) {
    addSensitiveValue(state, secret.toString('hex'));
    addSensitiveValue(state, secret.toString('base64'));
    addSensitiveValue(state, secret.toString('base64url'));
  }
  return client;
}

function plainHttpRequest() {
  return new Promise((resolve, reject) => {
    const request = http.request({
      hostname: 'mkap.local',
      port: 8080,
      method: 'GET',
      path: '/up',
      headers: { Host: 'mkap.local' }
    }, (response) => {
      response.resume();
      response.on('end', () => resolve({
        statusCode: response.statusCode,
        location: response.headers.location
      }));
    });
    request.on('error', reject);
    request.end();
  });
}

function challengeBody() {
  return Buffer.from(JSON.stringify({
    version: 1,
    client_id: 'CLIENT_001',
    method: 'GET',
    target: '/api/protected',
    body_sha256: encodeBase64Url(crypto.createHash('sha256').update(Buffer.alloc(0)).digest())
  }));
}

async function postChallenge(state) {
  const response = await new NodeHttpTransport({ requireHttps: true }).send({
    method: 'POST',
    url: baseUri + '/v1/auth/challenges',
    headers: {
      Accept: 'application/json',
      'Content-Type': 'application/json'
    },
    body: challengeBody()
  });
  if (response.body.length > 0) {
    addSensitiveValue(state, response.body.toString('utf8'));
  }
  return response;
}

async function authenticate(state) {
  const response = await createClient(state).request('GET', '/api/protected', Buffer.alloc(0));
  return response;
}

async function probeApplicationRoute() {
  const response = await new NodeHttpTransport({ requireHttps: true }).send({
    method: 'GET',
    url: baseUri + '/up',
    headers: {},
    body: Buffer.alloc(0)
  });
  assert(response.statusCode === 200, `Application health-route probe expected HTTP 200, received ${response.statusCode}.`);
}

async function verifyRequestSizeLimits(state) {
  const challengeResponse = await new NodeHttpTransport({ requireHttps: true }).send({
    method: 'POST',
    url: baseUri + '/v1/auth/challenges',
    headers: {
      Accept: 'application/json',
      'Content-Type': 'application/json'
    },
    body: Buffer.alloc(65537, 0x61)
  });
  assert(challengeResponse.statusCode === 413, `Oversized challenge body expected HTTP 413, received ${challengeResponse.statusCode}.`);
  console.log('PASS oversized challenge body rejected (HTTP 413).');

  const oversizedBody = Buffer.alloc(1048577, 0x61);
  const response = await createClient(state)
    .request('POST', '/api/protected', oversizedBody);
  assert(response.statusCode === 413, `Oversized authenticated body expected HTTP 413, received ${response.statusCode}.`);
  console.log('PASS oversized authenticated body rejected (HTTP 413).');
  saveState(state);
}

function decodeCapturedRequest(state) {
  const request = state.successfulRequest;
  assert(request && typeof request.url === 'string', 'No successful signed request was captured.');
  return {
    method: request.method,
    url: request.url,
    headers: request.headers,
    body: Buffer.from(request.bodyBase64, 'base64')
  };
}

async function replay(state, expectedStatus, label) {
  const response = await new NodeHttpTransport({ requireHttps: true })
    .send(decodeCapturedRequest(state));
  assert(response.statusCode === expectedStatus, `${label}: expected HTTP ${expectedStatus}, received ${response.statusCode}.`);
  console.log(`PASS ${label} (HTTP ${expectedStatus})`);
}

async function runBefore() {
  const state = loadState();
  const cleartextClientConfig = clientConfig('http://mkap.local:8080');
  let rejectedPlaintext = false;
  try {
    new MkapClient(cleartextClientConfig);
  } catch (error) {
    rejectedPlaintext = error.message === 'HTTPS is required';
  }
  assert(rejectedPlaintext, 'SDK did not reject a plaintext base URI by default.');
  let transportRejectedPlaintext = false;
  try {
    await new NodeHttpTransport().send({
      method: 'GET',
      url: 'http://mkap.local:8080/up',
      headers: {},
      body: Buffer.alloc(0)
    });
  } catch (error) {
    transportRejectedPlaintext = error.message === 'HTTPS is required';
  }
  assert(transportRejectedPlaintext, 'Node transport did not enforce HTTPS.');

  const redirect = await plainHttpRequest();
  assert(redirect.statusCode === 308, 'HTTP endpoint did not redirect permanently to HTTPS.');
  assert(String(redirect.location).startsWith('https://mkap.local:8443/'), 'HTTP redirect target is incorrect.');

  const health = await new NodeHttpTransport({ requireHttps: true }).send({
    method: 'GET',
    url: baseUri + '/up',
    headers: {},
    body: Buffer.alloc(0)
  });
  assert(health.statusCode === 200, 'Trusted HTTPS health endpoint did not return HTTP 200.');
  console.log('PASS HTTPS enforced, redirect active, and local CA trusted.');
  await verifyRequestSizeLimits(state);

  const valid = await authenticate(state);
  assert(valid.statusCode === 200, `Valid MKAP request expected HTTP 200, received ${valid.statusCode}.`);
  console.log('PASS valid protected request (HTTP 200).');

  const invalid = await createClient(state, { invalidProof: true })
    .request('GET', '/api/protected', Buffer.alloc(0));
  assert(invalid.statusCode === 401, `Invalid proof expected HTTP 401, received ${invalid.statusCode}.`);
  console.log('PASS invalid proof rejected (HTTP 401).');

  const expiredClient = new MkapClient(clientConfig(baseUri), {
    async send(request) {
      const response = await trackedTransport(state).send(request);
      if (request.url.endsWith('/v1/auth/challenges') && response.statusCode === 200) {
        await new Promise((resolve) => setTimeout(resolve, (challengeLifetime + 1) * 1000));
      }
      return response;
    }
  });
  const expired = await expiredClient.request('GET', '/api/protected', Buffer.alloc(0));
  assert(expired.statusCode === 401, `Expired challenge expected HTTP 401, received ${expired.statusCode}.`);
  console.log('PASS expired challenge rejected (HTTP 401).');
  saveState(state);
}

async function runReplayAfterRestart() {
  await replay(loadState(), 409, 'challenge replay rejected after app restart');
}

async function runMultiInstance() {
  const state = loadState();
  const client = createClient(state);
  const instances = new Set();
  const requestCount = 12;
  for (let index = 0; index < requestCount; index += 1) {
    if (index > 0) {
      await probeApplicationRoute();
    }
    const response = await client.request('GET', '/api/protected', Buffer.alloc(0));
    assert(response.statusCode === 200, `Multi-instance request ${index + 1} expected HTTP 200, received ${response.statusCode}.`);
    const payload = JSON.parse(response.body.toString('utf8'));
    instances.add(payload.instance);
  }
  assert(instances.size === 2, `Authenticated responses expected from both app instances, received ${instances.size}.`);
  console.log(
    `PASS ${requestCount} authenticated requests through the load balancer; protected responses came from ${instances.size} app instance(s).`
  );

  const raceClient = createClient(state, { concurrentReplay: true });
  const accepted = await raceClient.request('GET', '/api/protected', Buffer.alloc(0));
  assert(accepted.statusCode === 200, 'The concurrent replay race did not preserve one successful request.');
  assert(
    state.concurrentReplayStatuses.length === 16
      && state.concurrentReplayStatuses.filter((status) => status === 409).length === 15,
    `Concurrent replay expected one HTTP 200 and fifteen HTTP 409 responses, received ${JSON.stringify(state.concurrentReplayStatuses)}.`
  );
  console.log('PASS 16 concurrent duplicate proofs produced one HTTP 200 and fifteen HTTP 409 responses.');
  saveState(state);
}

async function runRateLimit() {
  const state = loadState();
  let limited = false;
  let requestCount = 0;
  for (let index = 0; index < challengeLimit + 1; index += 1) {
    const response = await postChallenge(state);
    requestCount += 1;
    if (response.statusCode === 429) {
      limited = true;
      break;
    }
    assert(response.statusCode === 200, `Challenge rate test expected HTTP 200 or 429, received ${response.statusCode}.`);
  }
  assert(limited, `Shared rate limit was not enforced within ${challengeLimit + 1} requests.`);
  console.log(`PASS shared challenge rate limit returned HTTP 429 on request ${requestCount}.`);
  saveState(state);
}

async function runPersistedRateLimit() {
  const response = await postChallenge(loadState());
  assert(response.statusCode === 429, `Persisted rate counter expected HTTP 429 after Redis restart, received ${response.statusCode}.`);
  console.log('PASS Redis rate-limit state persisted across Redis container restart (HTTP 429).');
}

async function runBackendFailure(expectedStatus, backendName) {
  const state = loadState();
  const response = await postChallenge(state);
  assert(response.statusCode === expectedStatus, `${backendName} outage expected HTTP ${expectedStatus}, received ${response.statusCode}.`);
  console.log(`PASS ${backendName} outage failed closed (HTTP ${expectedStatus}).`);
  saveState(state);
}

async function runRestoredRequest(label) {
  const state = loadState();
  const response = await authenticate(state);
  assert(response.statusCode === 200, `${label} expected HTTP 200, received ${response.statusCode}.`);
  console.log(`PASS ${label} (HTTP 200).`);
  saveState(state);
}

async function main() {
  const phase = process.argv[2];
  if (phase === 'before') {
    await runBefore();
  } else if (phase === 'replay-after-restart') {
    await runReplayAfterRestart();
  } else if (phase === 'multi-instance') {
    await runMultiInstance();
  } else if (phase === 'cross-instance-replay') {
    await replay(loadState(), 409, 'challenge replay rejected on a different app instance');
  } else if (phase === 'rate-limit') {
    await runRateLimit();
  } else if (phase === 'rate-limit-after-redis-restart') {
    await runPersistedRateLimit();
  } else if (phase === 'database-down') {
    await runBackendFailure(500, 'database');
  } else if (phase === 'redis-down') {
    await runBackendFailure(500, 'Redis');
  } else if (phase === 'database-restored') {
    await runRestoredRequest('database restart preserved service data');
  } else if (phase === 'redis-restored') {
    await runRestoredRequest('Redis restart recovered service');
  } else {
    throw new Error('Unknown validation phase.');
  }
}

main().catch((error) => {
  console.error(`FAIL ${error.message}`);
  process.exitCode = 1;
});
