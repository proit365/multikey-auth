<?php

declare(strict_types=1);

namespace ProIT365\MultiKeyAuth\Core\Export;

use ProIT365\MultiKeyAuth\Core\Storage\EncryptedSecret;
use ProIT365\MultiKeyAuth\Core\Storage\MasterKey;
use ProIT365\MultiKeyAuth\Core\Storage\SecretCipher;
use ProIT365\MultiKeyAuth\Core\Encoding\Base64Url;

final class ExportManager
{
    public const MAXIMUM_PROTECTED_EXPORT_BYTES = 100_663_296;
    private const MAXIMUM_MANIFEST_BYTES = 67_108_864;
    private const MAXIMUM_CIPHERTEXT_BASE64URL_BYTES = 89_478_488;

    public function __construct(private readonly SecretCipher $cipher)
    {
    }

    public function createPlaintextJson(KeyExport $export): string
    {
        $json = json_encode(
            $export->manifest(),
            JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR
        );
        return $json;
    }

    public function checksum(KeyExport $export): string
    {
        return hash('sha256', $this->createPlaintextJson($export), true);
    }

    public function createProtectedJson(KeyExport $export, ExportWrappingKey $wrappingKey): string
    {
        $manifest = $export->manifest();
        (new ExportValidator())->validate($manifest);
        $associatedData = $this->protectedAssociatedData(
            $export->clientId,
            $export->poolId,
            $export->poolVersion,
            $export->exportVersion,
            $wrappingKey->version
        );
        $encrypted = $this->cipher->encryptEnvelope(
            $this->createPlaintextJson($export),
            new MasterKey($wrappingKey->bytes(), $wrappingKey->version),
            $associatedData
        );

        return json_encode([
            'format_version' => 1,
            'algorithm' => 'AES-256-GCM',
            'key_version' => $encrypted->keyVersion,
            'client_id' => $export->clientId,
            'pool_id' => $export->poolId,
            'pool_version' => $export->poolVersion,
            'export_version' => $export->exportVersion,
            'nonce' => Base64Url::encode($encrypted->nonce),
            'ciphertext' => Base64Url::encode($encrypted->ciphertext),
            'tag' => Base64Url::encode($encrypted->tag),
        ], JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR);
    }

    public function openProtectedJson(string $json, ExportWrappingKey $wrappingKey): string
    {
        if (strlen($json) > self::MAXIMUM_PROTECTED_EXPORT_BYTES) {
            throw new \InvalidArgumentException('Protected export exceeds the configured size limit.');
        }
        $envelope = json_decode($json, true, 32, JSON_THROW_ON_ERROR);
        if (!is_array($envelope) || array_is_list($envelope)) {
            throw new \InvalidArgumentException('Protected export envelope must be a JSON object.');
        }

        $required = [
            'format_version',
            'algorithm',
            'key_version',
            'client_id',
            'pool_id',
            'pool_version',
            'export_version',
            'nonce',
            'ciphertext',
            'tag',
        ];
        if (array_diff($required, array_keys($envelope)) !== []
            || array_diff(array_keys($envelope), $required) !== []) {
            throw new \InvalidArgumentException('Protected export envelope fields are invalid.');
        }
        if ($envelope['format_version'] !== 1 || $envelope['algorithm'] !== 'AES-256-GCM') {
            throw new \InvalidArgumentException('Unsupported protected export envelope format.');
        }
        foreach (['client_id', 'pool_id', 'nonce', 'ciphertext', 'tag'] as $field) {
            if (!is_string($envelope[$field]) || $envelope[$field] === '') {
                throw new \InvalidArgumentException('Invalid protected export field: ' . $field);
            }
        }
        foreach (['key_version', 'pool_version', 'export_version'] as $field) {
            if (!is_int($envelope[$field]) || $envelope[$field] < 1 || $envelope[$field] > 0xffffffff) {
                throw new \InvalidArgumentException('Invalid protected export field: ' . $field);
            }
        }
        if ($envelope['key_version'] !== $wrappingKey->version) {
            throw new \InvalidArgumentException('Protected export wrapping-key version does not match.');
        }
        if (strlen($envelope['client_id']) > 128 || strlen($envelope['pool_id']) > 128) {
            throw new \InvalidArgumentException('Protected export client or pool identifier is too long.');
        }

        $nonce = $this->decodeCanonicalBase64Url($envelope['nonce'], 12);
        $ciphertext = $this->decodeCanonicalBase64Url(
            $envelope['ciphertext'],
            -1,
            self::MAXIMUM_CIPHERTEXT_BASE64URL_BYTES
        );
        $tag = $this->decodeCanonicalBase64Url($envelope['tag'], 16);
        if (strlen($ciphertext) > self::MAXIMUM_MANIFEST_BYTES) {
            throw new \InvalidArgumentException('Protected export plaintext exceeds the configured size limit.');
        }

        $plaintext = $this->cipher->decrypt(
            new EncryptedSecret($ciphertext, $nonce, $tag, $wrappingKey->version),
            new MasterKey($wrappingKey->bytes(), $wrappingKey->version),
            $this->protectedAssociatedData(
                $envelope['client_id'],
                $envelope['pool_id'],
                $envelope['pool_version'],
                $envelope['export_version'],
                $envelope['key_version']
            ),
            null
        );
        $manifest = json_decode($plaintext, true, 512, JSON_THROW_ON_ERROR);
        if (!is_array($manifest) || array_is_list($manifest)) {
            throw new \InvalidArgumentException('Protected export manifest must be a JSON object.');
        }
        (new ExportValidator())->validate($manifest);
        if ($manifest['client_id'] !== $envelope['client_id']
            || $manifest['pool_id'] !== $envelope['pool_id']
            || $manifest['pool_version'] !== $envelope['pool_version']
            || $manifest['export_version'] !== $envelope['export_version']) {
            throw new \InvalidArgumentException('Protected export metadata does not match its encrypted manifest.');
        }

        return $plaintext;
    }

    public function createProtectedEnvelope(KeyExport $export, MasterKey $wrappingKey): EncryptedSecret
    {
        $plaintext = $this->createPlaintextJson($export);
        $associatedData = 'MKAP-EXPORT-V1'
            . chr(0)
            . $export->clientId
            . chr(0)
            . $export->poolId
            . chr(0)
            . pack('N', $export->exportVersion);

        return $this->cipher->encryptEnvelope(
            $plaintext,
            $wrappingKey,
            $associatedData
        );
    }

    public function openProtectedEnvelope(
        EncryptedSecret $envelope,
        MasterKey $wrappingKey,
        string $clientId,
        string $poolId,
        int $exportVersion
    ): array {
        $associatedData = 'MKAP-EXPORT-V1'
            . chr(0)
            . $clientId
            . chr(0)
            . $poolId
            . chr(0)
            . pack('N', $exportVersion);

        $plaintext = $this->cipher->decrypt($envelope, $wrappingKey, $associatedData, null);
        $manifest = json_decode($plaintext, true, 512, JSON_THROW_ON_ERROR);

        return (new ExportValidator())->validate($manifest);
    }

    private function protectedAssociatedData(
        string $clientId,
        string $poolId,
        int $poolVersion,
        int $exportVersion,
        int $keyVersion
    ): string {
        return "MKAP-EXPORT-ENVELOPE-V1\0"
            . pack('N', strlen($clientId)) . $clientId
            . pack('N', strlen($poolId)) . $poolId
            . pack('N', $poolVersion)
            . pack('N', $exportVersion)
            . pack('N', $keyVersion);
    }

    private function decodeCanonicalBase64Url(
        string $value,
        int $exactLength,
        int $maximumEncodedLength = 8_388_608
    ): string {
        $decoded = Base64Url::decode($value, $exactLength, $maximumEncodedLength);
        if (Base64Url::encode($decoded) !== $value) {
            throw new \InvalidArgumentException('Protected export contains non-canonical base64url data.');
        }
        return $decoded;
    }
}
