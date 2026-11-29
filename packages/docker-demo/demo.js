'use strict';

const assert = require('assert');
const {
  MkapClient,
  NodeHttpTransport,
  encodeBase64Url
} = require('@proit365/multikey-auth');

const baseUri = process.env.MKAP_BASE_URI || 'http://server:8080';
const exportPath = process.env.MKAP_EXPORT_PATH || '/var/lib/mkap-demo/client-export.json';
const target = '/api/orders';
const body = Buffer.from('{"sku":"MKAP-DEMO","quantity":1}', 'utf8');

class ScenarioTransport {
  constructor(scenario) {
    this.scenario = scenario;
    this.delegate = new NodeHttpTransport({ requireHttps: false });
    this.challenge = null;
    this.replayResponse = null;
  }

  async send(request) {
    const requestUrl = new URL(request.url);
    if (requestUrl.pathname === '/v1/auth/challenges') {
      const response = await this.delegate.send(request);
      if (response.statusCode === 200) {
        this.challenge = JSON.parse(response.body.toString('utf8'));
      }
      return response;
    }

    if (requestUrl.pathname !== target) {
      return this.delegate.send(request);
    }
    if (!this.challenge) {
      throw new Error('SDK attempted the protected request before obtaining a challenge.');
    }

    if (this.scenario === 'invalid-proof') {
      const proof = Buffer.from(request.headers['X-MKAP-Proof'], 'base64url');
      proof[0] ^= 1;
      return this.delegate.send({
        ...request,
        headers: {
          ...request.headers,
          'X-MKAP-Proof': encodeBase64Url(proof)
        }
      });
    }

    if (this.scenario === 'expired-challenge') {
      const waitMs = this.challenge.expires_at * 1000 - Date.now() + 1100;
      if (waitMs > 0) {
        await new Promise((resolve) => setTimeout(resolve, waitMs));
      }
      return this.delegate.send(request);
    }

    if (this.scenario === 'replay') {
      const firstResponse = await this.delegate.send(request);
      this.replayResponse = await this.delegate.send(request);
      return firstResponse;
    }

    return this.delegate.send(request);
  }
}

function createClient(transport) {
  return new MkapClient({
    baseUri,
    clientId: 'DEMO_CLIENT',
    poolVersion: 1,
    identifierLength: 6,
    identifierAlphabet: 'abcdefghijklmnopqrstuvwxyz0123456789',
    exportPath,
    requireHttps: false
  }, transport);
}

function checkStatus(name, response, expectedStatus) {
  assert.strictEqual(
    response.statusCode,
    expectedStatus,
    `${name}: expected HTTP ${expectedStatus}, received HTTP ${response.statusCode}`
  );
  process.stdout.write(`PASS ${name}: HTTP ${response.statusCode}\n`);
}

async function main() {
  const success = await createClient(new NodeHttpTransport({ requireHttps: false }))
    .request('POST', target, body);
  checkStatus('authenticated request', success, 200);
  assert.strictEqual(JSON.parse(success.body.toString('utf8')).authenticated, true);

  const invalidProof = new ScenarioTransport('invalid-proof');
  checkStatus(
    'invalid proof rejected',
    await createClient(invalidProof).request('POST', target, body),
    401
  );

  const expiredChallenge = new ScenarioTransport('expired-challenge');
  checkStatus(
    'expired challenge rejected',
    await createClient(expiredChallenge).request('POST', target, body),
    401
  );

  const replay = new ScenarioTransport('replay');
  checkStatus(
    'first use of challenge accepted',
    await createClient(replay).request('POST', target, body),
    200
  );
  checkStatus('reused challenge rejected', replay.replayResponse, 409);

  process.stdout.write('All MKAP Docker demo scenarios passed.\n');
}

main().catch((error) => {
  console.error(error && error.stack ? error.stack : error);
  process.exitCode = 1;
});
