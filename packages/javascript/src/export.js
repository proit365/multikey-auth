'use strict';

const fs = require('fs');
const crypto = require('crypto');
const { TextDecoder } = require('util');
const { decodeBase64Url, lengthField, uint32 } = require('./encoding');

const maximumProtectedExportBytes = 100663296;
const maximumManifestBytes = 67108864;
const maximumCiphertextBase64UrlBytes = 89478488;

function validateExport(manifest) {
  if (!manifest || typeof manifest !== 'object' || Array.isArray(manifest)) {
    throw new Error('Export manifest must be an object');
  }
  const required = [
    'format_version', 'protocol_version', 'client_id', 'pool_id',
    'pool_version', 'export_version', 'created_at', 'identifier_length',
    'identifier_alphabet', 'secret_length_bytes', 'key_count', 'keys'
  ];
  for (const field of required) {
    if (!Object.prototype.hasOwnProperty.call(manifest, field)) {
      throw new Error('Export manifest is missing field: ' + field);
    }
  }
  if (manifest.format_version !== 1 || manifest.protocol_version !== 1) {
    throw new Error('Unsupported export or protocol version');
  }
  if (typeof manifest.client_id !== 'string'
      || Buffer.byteLength(manifest.client_id, 'utf8') < 1
      || Buffer.byteLength(manifest.client_id, 'utf8') > 128
      || typeof manifest.pool_id !== 'string'
      || Buffer.byteLength(manifest.pool_id, 'utf8') < 1
      || Buffer.byteLength(manifest.pool_id, 'utf8') > 128) {
    throw new Error('Export client or pool identifier is invalid');
  }
  for (const field of ['pool_version', 'export_version']) {
    if (!Number.isInteger(manifest[field]) || manifest[field] < 1 || manifest[field] > 0xffffffff) {
      throw new Error('Export version is outside the supported range');
    }
  }
  if (!Number.isInteger(manifest.identifier_length)
      || manifest.identifier_length < 1 || manifest.identifier_length > 256) {
    throw new Error('Invalid identifier length');
  }
  if (typeof manifest.identifier_alphabet !== 'string'
      || manifest.identifier_alphabet.length === 0
      || new Set(Array.from(manifest.identifier_alphabet)).size !== Array.from(manifest.identifier_alphabet).length) {
    throw new Error('Invalid identifier alphabet');
  }
  if (manifest.secret_length_bytes !== 32) {
    throw new Error('Export secret length must be 32 bytes');
  }
  if (!Number.isInteger(manifest.key_count) || manifest.key_count < 1
      || !Array.isArray(manifest.keys) || manifest.keys.length !== manifest.key_count) {
    throw new Error('Export key count is inconsistent');
  }

  const secrets = new Map();
  for (const key of manifest.keys) {
    if (!key || typeof key !== 'object'
        || typeof key.id !== 'string'
        || typeof key.secret !== 'string'
        || key.id.length !== manifest.identifier_length) {
      throw new Error('Malformed export key record');
    }
    if (secrets.has(key.id)) {
      throw new Error('Duplicate export key identifier');
    }
    for (const character of key.id) {
      if (!manifest.identifier_alphabet.includes(character)) {
        throw new Error('Export key identifier contains an invalid character');
      }
    }
    const secret = decodeBase64Url(key.secret, 32);
    secrets.set(key.id, secret);
  }

  return {
    clientId: manifest.client_id,
    poolId: manifest.pool_id,
    poolVersion: manifest.pool_version,
    identifierLength: manifest.identifier_length,
    identifierAlphabet: manifest.identifier_alphabet,
    secrets
  };
}

function loadExportJson(json) {
  if (typeof json !== 'string') {
    throw new TypeError('Export JSON must be a string');
  }
  if (Buffer.byteLength(json, 'utf8') > 67108864) {
    throw new Error('Export exceeds the configured size limit');
  }
  let manifest;
  try {
    manifest = JSON.parse(json);
  } catch (error) {
    throw new Error('Export is not valid JSON');
  }
  return validateExport(manifest);
}

function loadExportFile(path) {
  if (typeof path !== 'string' || path.length === 0) {
    throw new TypeError('Export path must be a non-empty string');
  }
  return loadExportJson(fs.readFileSync(path, 'utf8'));
}

function protectedExportAad(envelope) {
  return Buffer.concat([
    Buffer.from('MKAP-EXPORT-ENVELOPE-V1\0', 'ascii'),
    lengthField(envelope.client_id),
    lengthField(envelope.pool_id),
    uint32(envelope.pool_version),
    uint32(envelope.export_version),
    uint32(envelope.key_version)
  ]);
}

function loadProtectedExportJson(json, wrappingKey, wrappingKeyVersion) {
  if (typeof json !== 'string') {
    throw new TypeError('Protected export JSON must be a string');
  }
  if (Buffer.byteLength(json, 'utf8') > maximumProtectedExportBytes) {
    throw new Error('Protected export exceeds the configured size limit');
  }
  if (!Buffer.isBuffer(wrappingKey) || wrappingKey.length !== 32) {
    throw new TypeError('Export wrapping key must be a 32-byte Buffer');
  }
  if (!Number.isInteger(wrappingKeyVersion) || wrappingKeyVersion < 1
      || wrappingKeyVersion > 0xffffffff) {
    throw new RangeError('Export wrapping-key version is outside the supported range');
  }

  let envelope;
  try {
    envelope = JSON.parse(json);
  } catch (error) {
    throw new Error('Protected export is not valid JSON');
  }
  const required = [
    'format_version', 'algorithm', 'key_version', 'client_id', 'pool_id',
    'pool_version', 'export_version', 'nonce', 'ciphertext', 'tag'
  ];
  if (!envelope || typeof envelope !== 'object' || Array.isArray(envelope)
      || Object.keys(envelope).length !== required.length
      || required.some((field) => !Object.prototype.hasOwnProperty.call(envelope, field))) {
    throw new Error('Protected export envelope fields are invalid');
  }
  if (envelope.format_version !== 1 || envelope.algorithm !== 'AES-256-GCM') {
    throw new Error('Unsupported protected export envelope format');
  }
  for (const field of ['client_id', 'pool_id', 'nonce', 'ciphertext', 'tag']) {
    if (typeof envelope[field] !== 'string' || envelope[field].length === 0) {
      throw new Error('Invalid protected export field: ' + field);
    }
  }
  for (const field of ['key_version', 'pool_version', 'export_version']) {
    if (!Number.isInteger(envelope[field]) || envelope[field] < 1 || envelope[field] > 0xffffffff) {
      throw new Error('Invalid protected export field: ' + field);
    }
  }
  if (Buffer.byteLength(envelope.client_id, 'utf8') > 128
      || Buffer.byteLength(envelope.pool_id, 'utf8') > 128) {
    throw new Error('Protected export client or pool identifier is too long');
  }
  if (envelope.key_version !== wrappingKeyVersion) {
    throw new Error('Protected export wrapping-key version does not match');
  }

  const nonce = decodeBase64Url(envelope.nonce, 12);
  const ciphertext = decodeBase64Url(envelope.ciphertext, undefined, maximumCiphertextBase64UrlBytes);
  const tag = decodeBase64Url(envelope.tag, 16);
  if (ciphertext.length > maximumManifestBytes) {
    throw new Error('Protected export plaintext exceeds the configured size limit');
  }

  const decipher = crypto.createDecipheriv('aes-256-gcm', wrappingKey, nonce, { authTagLength: 16 });
  decipher.setAAD(protectedExportAad(envelope));
  decipher.setAuthTag(tag);
  const plaintext = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
  const manifestJson = new TextDecoder('utf-8', { fatal: true }).decode(plaintext);
  const pool = loadExportJson(manifestJson);
  const manifest = JSON.parse(manifestJson);
  if (manifest.client_id !== envelope.client_id
      || manifest.pool_id !== envelope.pool_id
      || manifest.pool_version !== envelope.pool_version
      || manifest.export_version !== envelope.export_version) {
    throw new Error('Protected export metadata does not match its encrypted manifest');
  }
  return pool;
}

function loadProtectedExportFile(path, wrappingKey, wrappingKeyVersion) {
  if (typeof path !== 'string' || path.length === 0) {
    throw new TypeError('Protected export path must be a non-empty string');
  }
  return loadProtectedExportJson(fs.readFileSync(path, 'utf8'), wrappingKey, wrappingKeyVersion);
}

module.exports = {
  validateExport,
  loadExportJson,
  loadExportFile,
  loadProtectedExportJson,
  loadProtectedExportFile
};
