<?php

declare(strict_types=1);

namespace App\Providers;

use ProIT365\MultiKeyAuth\Core\Export\ExportWrappingKey;
use ProIT365\MultiKeyAuth\Core\Export\ExportWrappingKeyProviderInterface;
use ProIT365\MultiKeyAuth\Core\Server\MasterKeyProviderInterface;
use ProIT365\MultiKeyAuth\Core\Storage\MasterKey;

final class MkapDemoSecretProvider implements MasterKeyProviderInterface, ExportWrappingKeyProviderInterface
{
    public function forPool(string $poolIdentifier): MasterKey
    {
        return new MasterKey($this->readSecret('master_key_file'), 1);
    }

    public function forExport(
        string $clientIdentifier,
        string $poolIdentifier,
        int $exportVersion
    ): ExportWrappingKey {
        return new ExportWrappingKey($this->readSecret('export_wrapping_key_file'), 1);
    }

    private function readSecret(string $configKey): string
    {
        $path = (string) config('multikey-auth-server.' . $configKey, '');
        if ($path === '') {
            throw new \LogicException('The required MKAP secret file is not configured.');
        }
        $value = file_get_contents($path);
        if ($value === false) {
            throw new \RuntimeException('Unable to read a configured MKAP secret file.');
        }
        $hex = trim($value);
        if (strlen($hex) !== 64 || !ctype_xdigit($hex)) {
            throw new \RuntimeException('A configured MKAP secret must contain 32-byte hexadecimal data.');
        }
        $bytes = hex2bin($hex);
        if ($bytes === false) {
            throw new \RuntimeException('A configured MKAP secret file is malformed.');
        }

        return $bytes;
    }
}
